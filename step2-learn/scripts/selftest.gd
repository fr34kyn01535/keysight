extends Node
## Self-test without headset or piano: `godot --headless --path . -- --selftest`
## Checks reading MIDI, the calibration maths and the practice logic.

var failures := 0


func _ready() -> void:
	print("=== SELF-TEST ===")
	TranslationServer.set_locale("en")   # the checks below look at the source text
	_test_songs()
	_test_calibration()
	_test_keyboard_finder()
	_test_follow()
	_test_session_play()
	_test_session_wait()
	_test_session_hand()
	_test_notation()
	_test_midi_no_watchdog()
	_test_translations()
	_test_legacy_files()
	_test_piano_sound()
	_test_place()
	_test_key_visibility()
	_test_input()
	_test_key_shape()
	_test_key_nav()
	_test_devices()
	_test_modifiers()
	await _test_page_sizes()
	_test_variants()
	_test_points()
	_test_fingering()
	_test_song_list()
	_test_music_xml()
	_test_next_keys()
	_test_timing_popup()
	_test_difficulty()
	_test_search_progress()
	_test_wifi_piano()
	await _test_sources()
	print("=== SELF-TEST DONE: %s ===" % ("OK" if failures == 0 else "%d FAILED" % failures))
	get_tree().quit(1 if failures > 0 else 0)


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ok    ", what)
	else:
		failures += 1
		print("  FAIL  ", what)


func _song_path(file: String) -> String:
	for e: Dictionary in load("res://scripts/main.gd").find_songs("res://songs"):
		if e["path"].get_file() == file:
			return e["path"]
	return ""


## Runs `what` for 0 .. count-1 on all cores.
func _for_each(count: int, what: Callable) -> void:
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(what, count, -1, true))


func _test_songs() -> void:
	print("-- songs")
	var files: Array = load("res://scripts/main.gd").find_songs("res://songs")
	_check(files.size() >= 4, "%d files in res://songs" % files.size())
	_check(is_equal_approx(roundf(MidiSong.load_file(_song_path("03 Ode to Joy (Beethoven).mid")).bpm()), 104.0), "tempo of the song is read")
	_check(files.all(func(e: Dictionary) -> bool: return e["category"] != ""), "every bundled song has a category")
	for e: Dictionary in files:
		var f: String = e["path"].get_file()
		var s := MidiSong.load_file(e["path"])
		var l := 0
		var r := 0
		var lo := 200
		var hi := 0
		for n in s.notes:
			if n["hand"] == 0:
				l += 1
			else:
				r += 1
			lo = mini(lo, n["pitch"])
			hi = maxi(hi, n["pitch"])
		print("  %-42s %4d notes  %5.1f s  L%d/R%d  %s-%s  pedal %d  %s" % [
			s.title, s.notes.size(), s.duration, l, r, MidiMonitor.note_name(lo), MidiMonitor.note_name(hi), s.pedal.size(), s.hand_rule])
		_check(s.error == "" and s.notes.size() > 10 and s.duration > 5.0, "read " + f)
		var sorted := true
		for i in range(1, s.notes.size()):
			if s.notes[i]["start"] < s.notes[i - 1]["start"]:
				sorted = false
		_check(sorted, "sorted " + f)
		var score := ScoreModel.new()
		score.build(s, s.notes)
		var heads := 0
		for bar: Dictionary in score.bars:
			for staff: Array in bar["staves"]:
				for v: Dictionary in staff:
					heads += v["heads"].size()
		_check(heads == s.notes.size() and l > 0 and r > 0, "sheet music has every note, both hands play: " + f)
	# Broken input must not crash.
	var bad := MidiSong.new()
	bad.parse(PackedByteArray([1, 2, 3]))
	_check(bad.error != "", "broken file gives a clean error: " + bad.error)


## Makes a keyboard with a known place and scale, simulates key presses with
## noise and an outlier, and checks that the fit finds the corners again.
func _test_calibration() -> void:
	print("-- calibration")
	var yaw := deg_to_rad(23.0)
	var scale := 0.985
	var xdir := Vector3(cos(yaw), 0, -sin(yaw))
	var zdir := xdir.cross(Vector3.UP).normalized()
	var left := Vector3(0.31, 0.72, -0.48)
	var w := PianoKeyboard.nominal_width()
	var right := left + xdir * w * scale
	var cal := AutoCalibrator.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var notes := [21, 108, 60, 40, 83, 66, 97]
	for note in notes:
		var kx := PianoKeyboard.key_center_x(note) * scale
		var depth := AutoCalibrator.DEPTH_BLACK if PianoKeyboard.is_black(note) else AutoCalibrator.DEPTH_WHITE
		depth += rng.randf_range(-0.01, 0.01)   # not pressed at exactly the same depth
		var p := left + xdir * kx - zdir * depth + Vector3.UP * (PianoKeyboard.key_top_y(note) - AutoCalibrator.BALL_BELOW_TOP)
		p += Vector3(rng.randf_range(-0.002, 0.002), rng.randf_range(-0.002, 0.002), rng.randf_range(-0.002, 0.002))
		cal.samples.append({"note": note, "p": p, "msec": 0})
	# Outlier (e.g. wrong hand chosen): 6 cm off.
	cal.samples.append({"note": 72, "p": left + xdir * PianoKeyboard.key_center_x(72) + Vector3(0, 0.06, 0.04), "msec": 0})
	var f := cal.fit()
	print("  fit: ok=%s n=%d dropped=%d scale=%.4f width=%.1f cm rms=%.1f mm %s" % [
		f.get("ok"), f.get("n", 0), f.get("dropped", 0), f.get("scale", 0), f.get("width", 0) * 100, f.get("rms", 0) * 1000, f.get("why", "")])
	_check(f.get("ok", false), "fit succeeded")
	if f.get("ok", false):
		var el: float = (f["left"] as Vector3).distance_to(left)
		var er: float = (f["right"] as Vector3).distance_to(right)
		print("  corner error left %.1f mm, right %.1f mm" % [el * 1000, er * 1000])
		_check(el < 0.012 and er < 0.012, "corners within 12 mm")
		_check(f["dropped"] >= 1, "outlier removed")
		_check(absf(f["scale"] - scale) < 0.01, "scale recovered")
		# Place it on a real keyboard node and compute a key back.
		var kb := PianoKeyboard.new()
		add_child(kb)
		kb.place_by_corners(f["left"], f["right"], Vector3.UP, true)
		var c4_world := kb.global_transform * Vector3(kb.local_x(60), 0, 0)
		var c4_true := left + xdir * PianoKeyboard.key_center_x(60) * scale
		print("  C4 centre error %.1f mm" % (c4_world.distance_to(c4_true) * 1000))
		_check(c4_world.distance_to(c4_true) < 0.012, "C4 is in the right place")
		kb.queue_free()
	# Too close together -> no fit.
	var cal2 := AutoCalibrator.new()
	cal2.samples.append({"note": 60, "p": Vector3(0, 0.7, 0), "msec": 0})
	cal2.samples.append({"note": 62, "p": Vector3(0.0235, 0.7, 0), "msec": 0})
	var f2 := cal2.fit()
	_check(not f2.get("ok", true), "too close together is refused: " + f2.get("why", ""))
	# Wrong scale (e.g. step 1 mistake: double trigger) -> refused.
	var cal3 := AutoCalibrator.new()
	cal3.samples.append({"note": 21, "p": Vector3(0, 0.7, 0), "msec": 0})
	cal3.samples.append({"note": 108, "p": Vector3(0.9, 0.7, 0), "msec": 0})
	var f3 := cal3.fit()
	_check(not f3.get("ok", true), "wrong width is refused: " + f3.get("why", ""))


func _test_follow() -> void:
	print("-- follow the piano")
	var piano := Transform3D(Basis(Vector3.UP, 0.4), Vector3(0.1, 0.70, -0.4))
	var seen := func(x: float, tilt := 0.0) -> Transform3D: return PianoFollower.level(piano * Transform3D(Basis(Vector3.BACK, tilt), Vector3(x, 0, 0)))
	_check(PianoFollower.ends_apart(seen.call(0.0, 0.02), piano) < 0.0001, "keys stay level")
	_check(not PianoFollower.combine([seen.call(0.0)]).origin.is_finite() and not PianoFollower.combine([seen.call(0.0), seen.call(0.03)]).origin.is_finite(), "one look, or two that disagree: don't move")
	_check(PianoFollower.ends_apart(PianoFollower.combine([seen.call(0.002), seen.call(0.05), seen.call(-0.002)]), piano) < 0.0001, "a wrong look in between is left out")
	_check(PianoFollower.ends_apart(PianoFollower.combine([seen.call(0.1), seen.call(0.1), seen.call(0.0), seen.call(0.0)]), piano) < 0.0001, "piano moved: the newer looks count")
	# The whole way of a look, with a piano that was moved by 6 cm.
	var f := PianoFollower.new()
	var at_keys := [piano]
	f.state = PianoFollower.RUNNING
	f.keys = func() -> Transform3D: return at_keys[0]
	f.moved.connect(func(to: Transform3D) -> void: at_keys[0] = to)
	var look := func(x: float, cameras: int) -> void:
		f._latest = {"keys": at_keys[0], "head": Transform3D(Basis.IDENTITY, Vector3(0, 1.2, 0))}
		f._found({"ok": true, "why": "", "at": seen.call(x), "cameras": cameras})
	for i in 8:
		look.call(0.0, 2)
	_check(f.sure and not f.far_off(), "the piano is where the keys are: no warning")
	look.call(0.06, 1)
	_check(not f.far_off(), "one camera alone doesn't warn")
	look.call(0.06, 2)
	_check(f.far_off() and PianoFollower.ends_apart(at_keys[0], piano) < 0.0001, "both see it elsewhere: warns at once, moves nothing yet")
	look.call(0.0, 2)
	_check(not f.far_off(), "a wrong look: the warning goes away")
	for i in 3:
		look.call(0.06, 2)
	_check(not f.far_off() and PianoFollower.ends_apart(at_keys[0], seen.call(0.06)) < 0.0001, "three that agree: the keys move there")
	f.free()
	var axes := {"plus_x": [-1, 0, 0], "plus_z": [0, 0, -1], "position": [0, 0, 0]}
	var lens := {"cameraModel": "kb", "fx": 330, "fy": 330, "cx": 520, "cy": 510, "k1": 0, "k2": 0, "k3": 0, "k4": 0}
	var cam := func(n: String, x: float) -> Dictionary: return {"sourceCamera": n, "intrinsics": [lens], "extrinsics": {"plus_x": [1, 0, 0], "plus_z": [0, 0, 1], "position": [x, 0, 0]}}
	var cams := HeadsetCameras.read_lenses({"cad": {"__head": axes, "cameras": [{"plus_x": [1, 0, 0], "plus_z": [0, 0, 1], "position": [-50, 0, 30]}]}, "cameras": [cam.call("slam_right", 0.0), cam.call("slam_left", 100.0)]}, {})
	_check(cams.size() == 2 and (cams[0]["on_head"].origin as Vector3).is_equal_approx(Vector3(0.05, 0, -0.03)) and (cams[1]["on_head"].origin as Vector3).is_equal_approx(Vector3(-0.05, 0, -0.03)), "right and left camera sit on their side of the head")


## A picture of a keyboard as a camera would see it, drawn point by point.
func _draw_keyboard(at: Transform3D, cam: Dictionary, hand_from: float, hand_to: float) -> Image:
	var size := 528
	var img := PackedByteArray()
	img.resize(size * size)
	img.fill(45)
	var layers := [[], []]
	var w := PianoKeyboard.nominal_width()
	for i in 640:
		var x := (i / 639.0 - 0.5) * (w + 0.04)
		var in_black := false
		for n in range(21, 109):
			in_black = in_black or PianoKeyboard.is_black(n) and absf(PianoKeyboard.key_center_x(n) - w / 2.0 - x) < 0.006
		for j in 80:
			var z := 0.02 - j * 0.0022
			var hand := x > hand_from and x < hand_to
			if hand:
				layers[1].append([Vector3(x, 0.05, z), 110])
			elif in_black and z < -0.055 and z > -0.15:
				layers[1].append([Vector3(x, 0.022, z), 40])
			else:
				var white := z < 0.0 and z > -0.15 and absf(x) < w / 2.0
				layers[0].append([Vector3(x, 0.012, z), (200 if z > -0.055 else 170) if white else 30])
	for layer: Array in layers:
		var pts := PackedVector3Array()
		for e: Array in layer:
			pts.append(e[0])
		var xy := KeyboardFinder.project(pts, at, cam)
		for i in layer.size():
			var px := floori(xy[i * 2])
			var py := floori(xy[i * 2 + 1])
			if px >= 0 and py >= 0 and px < size - 1 and py < size - 1:
				for o: int in [0, 1, size, size + 1]:
					img[py * size + px + o] = layer[i][1]
	return Image.create_from_data(size, size, false, Image.FORMAT_L8, img)


func _test_keyboard_finder() -> void:
	print("-- keyboard finder")
	var kb := Transform3D(Basis(Vector3.UP, 0.3), Vector3(0.2, 0.7, -0.5))
	var cams := []
	for x: float in [-0.055, 0.055]:   # above the keys, looking down
		var eye := kb * Vector3(x, 0.50, 0.10)
		var z := (kb * Vector3(x * 2.0, 0, -0.06) - eye).normalized()
		var side := kb.basis.x
		cams.append({"lens": [165.0, 165.0, 263.5, 263.5, 0.035, -0.01, -0.002, -0.0004], "at": Transform3D(Basis(side, z.cross(side).normalized(), z).orthonormalized(), eye)})
	var pictures := [_draw_keyboard(kb, cams[1], 0.05, 0.20), _draw_keyboard(kb, cams[0], 0.05, 0.20)]   # in any order, a hand in the way
	var guess := kb * Transform3D(Basis(Vector3.UP, 0.015), Vector3(0.028, -0.006, 0.012))
	var r := KeyboardFinder.find(pictures, cams, guess)
	_check(r["ok"], "found from 3 cm away, with a hand on the keys %s" % r["why"])
	if r.has("at"):
		var off := maxf((r["at"] * Vector3(-0.6, 0, 0)).distance_to(kb * Vector3(-0.6, 0, 0)), (r["at"] * Vector3(0.6, 0, 0)).distance_to(kb * Vector3(0.6, 0, 0)))
		_check(off < 0.006, "at most %.1f mm off at the ends" % (off * 1000.0))
	var far_off := kb * Transform3D(Basis(Vector3.UP, 0.3), Vector3(-0.2, -0.12, 0.09))
	_check(not KeyboardFinder.find(pictures, cams, far_off)["ok"], "25 cm away and turned: not found by the quick look")
	r = KeyboardFinder.search(pictures, cams, [far_off])
	_check(r["ok"] and (r["at"].origin as Vector3).distance_to(kb.origin) < 0.008, "but by the wide search %s" % r["why"])
	var empty := Image.create(528, 528, false, Image.FORMAT_L8)
	_check(not KeyboardFinder.find([empty, empty], cams, guess)["ok"], "nothing found in dark pictures")
	var covered := [_draw_keyboard(kb, cams[0], -0.7, 0.35)]
	_check(not KeyboardFinder.find(covered, cams, guess)["ok"], "not trusted when most keys are covered")


func _load_session(file: String) -> PracticeSession:
	var s := PracticeSession.new()
	s.load_song(MidiSong.load_file(_song_path(file)))
	return s


## Plays all notes with timing noise; 3 missed, 2 wrong.
func _test_session_play() -> void:
	print("-- play along (Ode to Joy, 80%)")
	var s := _load_session("03 Ode to Joy (Beethoven).mid")
	s.set_wait_mode(false)
	s.speed = 0.8
	s.playing = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var dt := 1.0 / 72.0
	var queue: Array = []   # [song_t, pitch, vel]
	var skip := [10, 40, 70]
	for i in s.notes.size():
		if i in skip:
			continue
		var n: Dictionary = s.notes[i]
		var off := rng.randfn(0.035, 0.03) * s.speed   # slightly late
		queue.append([n["start"] + off, n["pitch"], clampi(n["vel"] + rng.randi_range(-10, 10), 1, 127), n["end"] + off * 0.7])
	queue.sort_custom(func(a, b): return a[0] < b[0])
	var qi := 0
	var offs: Array = []
	var wrong_sent := 0
	var guard := 0
	while not s.done and guard < 200000:
		guard += 1
		s.update(dt)
		while qi < queue.size() and queue[qi][0] <= s.t:
			var q: Array = queue[qi]
			s.note_on(q[1], q[2])
			offs.append([q[3], q[1]])
			if qi == 30 or qi == 60:
				s.note_on(q[1] + 1, 60)   # wrong key next to it
				wrong_sent += 1
			qi += 1
		for o in offs.duplicate():
			if o[0] <= s.t:
				s.note_off(o[1])
				offs.erase(o)
	print("  hit %d  missed %d  wrong %d  (notes %d)" % [s.hits, s.missed, s.wrong, s.notes.size()])
	_check(s.done, "song ends")
	_check(s.missed == 3, "3 missed detected")
	_check(s.wrong == wrong_sent, "%d wrong detected" % wrong_sent)
	_check(s.hits == s.notes.size() - 3, "the rest hit")
	var rep := s.build_report()
	print("  ---\n  " + rep.replace("\n", "\n  "))
	_check(rep.contains("Timing: average +"), "report notices late playing")


## Wait mode: the clock must stand still until the right keys are pressed.
func _test_session_wait() -> void:
	print("-- wait mode (Twinkle)")
	var s := _load_session("01 Twinkle Twinkle Little Star (traditional).mid")
	s.set_wait_mode(true)
	s.speed = 1.0
	s.restart()
	var short_view := NoteHighway.SHORT_HEIGHT / NoteHighway.FALL_SPEED
	_check(s.notes[0]["start"] > s.t and s.notes[0]["start"] < s.t + short_view, "first note is in view before the first key")
	s.seek(-5.0)
	_check(s.notes[0]["start"] < s.t + short_view, "first note is still in view after going back")
	# The clock only starts on the first correct key.
	var r0 := s.note_on(s.notes[0]["pitch"] + 1, 60)
	_check(not s.playing and r0["kind"] == "free", "wrong key doesn't start the clock")
	var r1 := s.note_on(s.notes[0]["pitch"], 60)
	_check(s.playing and r1["kind"] == "hit", "correct first key starts the clock")
	# Play the rest of the first chord (e.g. the left hand) too.
	for k in s.groups[0]["idx"]:
		if s.notes[k]["state"] == NoteHighway.PENDING:
			s.note_on(s.notes[k]["pitch"], 60)
	var dt := 1.0 / 72.0
	for i in 400:
		s.update(dt)
	var g1: float = s.groups[1]["time"]
	_check(absf(s.t - g1) < 0.001 and s.waiting, "clock waits at chord 2 (t=%.2f, chord %.2f)" % [s.t, g1])
	var r2 := s.note_on(40, 60)
	_check(r2["kind"] == "wrong" or r2["kind"] == "other", "another key counts as wrong")
	# Play all chords.
	var guard := 0
	while not s.done and guard < 100000:
		guard += 1
		if s.waiting:
			for k in s.groups[s._gi]["idx"]:
				if s.notes[k]["state"] == NoteHighway.PENDING:
					s.note_on(s.notes[k]["pitch"], 70)
		s.update(dt)
	_check(s.done and s.missed == 0 and s.hits == s.notes.size(), "all %d notes hit in wait mode" % s.notes.size())


func _test_session_hand() -> void:
	print("-- per hand (Frere Jacques, right only)")
	var s := _load_session("02 Frere Jacques - round (traditional).mid")
	s.set_wait_mode(true)
	s.set_practice_hand(1)
	s.restart()
	var first_right: Dictionary = s.notes.filter(func(n: Dictionary) -> bool: return n["hand"] == 1)[0]
	_check(absf(first_right["start"] - s.t - PracticeSession.EARLY_WAIT) < 0.001, "starts at the first note of the chosen hand")
	var right := 0
	for n in s.notes:
		if n["hand"] == 1:
			right += 1
	var guard := 0
	s.playing = true
	while not s.done and guard < 200000:
		guard += 1
		if s.waiting:
			for k in s.groups[s._gi]["idx"]:
				if s.notes[k]["state"] == NoteHighway.PENDING:
					s.note_on(s.notes[k]["pitch"], 70)
		s.update(1.0 / 72.0)
	_check(s.done and s.hits == right, "only right-hand notes needed (%d of %d)" % [s.hits, s.notes.size()])


func _test_notation() -> void:
	print("-- score")
	var sp := ScoreModel.spell(61, 2)
	_check(sp["letter"] == 0 and sp["alter"] == 1, "C#4 in D major spelled as C sharp")
	sp = ScoreModel.spell(61, -3)
	_check(sp["letter"] == 1 and sp["alter"] == -1, "C#4 in E flat major spelled as D flat")
	_check(ScoreModel.staff_pos(ScoreModel.spell(64, 0)["step"], true) == 0, "E4 on the bottom line (treble clef)")
	_check(ScoreModel.staff_pos(ScoreModel.spell(77, 0)["step"], true) == 8, "F5 on the top line")
	_check(ScoreModel.staff_pos(ScoreModel.spell(43, 0)["step"], false) == 0, "G2 on the bottom line (bass clef)")
	_check(ScoreModel.staff_pos(ScoreModel.spell(60, 0)["step"], true) == -2, "middle C on the first ledger line")
	_check(ScoreModel.key_alter(3, 1) == 1 and ScoreModel.key_alter(6, -1) == -1 and ScoreModel.key_alter(0, 1) == 0, "key signature: F sharp in G, B flat in F")
	_check(ScoreModel.note_value(5) == 4 and ScoreModel.note_value(6) == 6 and ScoreModel.note_value(16) == 16, "quantise note values")
	# Key estimation: G major scale
	var g_notes: Array = []
	var scale := [55, 57, 59, 60, 62, 64, 66, 67, 71, 74, 79, 62, 67]
	for i in scale.size():
		g_notes.append({"pitch": scale[i], "start": i * 0.5, "end": i * 0.5 + 0.45})
	_check(ScoreModel.estimate_key(g_notes)[0] == 1, "G major recognised (1 sharp): %s" % [ScoreModel.estimate_key(g_notes)])
	# Ode to Joy: C major, 4/4, first bar = four quarter notes in the right hand
	var song := MidiSong.load_file(_song_path("03 Ode to Joy (Beethoven).mid"))
	var sess := PracticeSession.new()
	sess.load_song(song)
	var m := ScoreModel.new()
	m.build(song, sess.notes)
	print("  Ode to Joy: %d bars, %d/%d, key signature %d, %d bars per page" % [m.bars.size(), m.num, m.den, m.fifths, m.bars_per_page])
	_check(m.fifths == 0 and m.num == 4 and m.den == 4, "C major and 4/4")
	var first: Array = m.bars[0]["staves"][0]
	var durs := []
	for e in first:
		durs.append(e["dur"])
	_check(durs == [4.0, 4.0, 4.0, 4.0], "first bar right hand = four quarter notes: %s" % [durs])
	_check(m.bars.size() == 16, "16 bars")
	# Accidentals within a bar: F#4 and then F4 -> natural sign
	var acc_notes: Array = [
		{"pitch": 66, "start": 0.0, "end": 0.4, "start_tick": 0, "end_tick": 480, "hand": 1},
		{"pitch": 65, "start": 0.5, "end": 0.9, "start_tick": 480, "end_tick": 960, "hand": 1},
		{"pitch": 48, "start": 0.0, "end": 1.9, "start_tick": 0, "end_tick": 1920, "hand": 0},
	]
	var fake := MidiSong.new()
	fake.key_sig = 0
	var m2 := ScoreModel.new()
	m2.build(fake, acc_notes)
	var tre: Array = m2.bars[0]["staves"][0]
	_check(tre[0]["heads"][0]["acc"] == 1 and tre[1]["heads"][0]["acc"] == 0, "F sharp then F in one bar: sharp, then natural sign")
	_check(tre.size() == 3 and tre[2]["rest"], "rest filled in after the notes")
	var bas: Array = m2.bars[0]["staves"][1]
	_check(bas[0]["dur"] == 16, "whole note in the bass")


## Regression test (bug of 14 Nov): a connected MIDI device must never be
## "disconnected" because it is silent or because a system file looks
## empty. After a minute without events the device must still be there.
func _test_midi_no_watchdog() -> void:
	print("-- MIDI without watchdog")
	var m := MidiMonitor.new()   # deliberately not added to the tree: don't open real MIDI
	m.devices = PackedStringArray(["Test piano"])
	var lost := [false]
	m.devices_changed.connect(func(d: PackedStringArray) -> void:
		if d.is_empty():
			lost[0] = true)
	for i in 60 * 60:
		m._process(1.0 / 60.0)
	_check(not lost[0] and m.devices.size() == 1, "60 s of silence: piano stays connected")
	m.free()


## Every language must have every text, with the same placeholders (%d, %s, ...)
## in the same order; otherwise formatting only breaks in that language.
func _test_translations() -> void:
	print("-- translations")
	var fmt := RegEx.create_from_string("%[+]?[0-9]*[.]?[0-9]*[a-z%]")
	var holders := func(s: String) -> Array:
		return fmt.search_all(s).map(func(m: RegExMatch) -> String: return m.get_string())
	# All tr("...") in the source (in an export the scripts can't be read: empty then).
	var used := {}
	var call := RegEx.create_from_string("(?:\\btr|\\.translate)\\(\"((?:[^\"\\\\]|\\\\.)*)\"\\)")
	for f in DirAccess.get_files_at("res://scripts"):
		if f.get_extension() == "gd" and f != "selftest.gd":
			for m in call.search_all(FileAccess.get_file_as_string("res://scripts/" + f)):
				used[m.get_string(1).c_unescape()] = true
	var langs := Languages.codes().filter(func(c: String) -> bool: return c != Languages.SOURCE)
	_check("nl" in langs and "de" in langs, "languages found: %s" % [langs])
	var ids := used.duplicate()   # also fixed texts without tr(): everything the template has
	var template := RegEx.create_from_string("(?m)^msgid \"((?:[^\"\\\\]|\\\\.)+)\"$")
	var in_template := {}
	for m in template.search_all(FileAccess.get_file_as_string(Languages.DIR + "/messages.pot")):
		in_template[m.get_string(1).c_unescape()] = true
	if not in_template.is_empty():   # the template is not part of an export
		var absent := used.keys().filter(func(id: String) -> bool: return not id in in_template)
		_check(absent.is_empty(), "messages.pot has every text %s" % [absent])
	ids.merge(in_template)
	for lang in langs:
		for id in Languages.catalog(lang).get_message_list():
			ids[String(id)] = true
	for lang in langs:
		var t := Languages.catalog(lang)
		var have := t.get_message_list()
		var missing := ids.keys().filter(func(id: String) -> bool: return not id in have or String(t.get_message(id)) == "")
		_check(missing.is_empty(), "%s: %d texts, nothing untranslated %s" % [lang, have.size(), missing])
		var bad := ids.keys().filter(func(id: String) -> bool:
			return not id in missing and holders.call(id) != holders.call(String(t.get_message(id))))
		_check(bad.is_empty(), "%s: placeholders match %s" % [lang, bad])
	for want in [["en", "Done"], ["nl", "Klaar"], ["de", "Fertig"], ["xx", "Done"]]:
		Languages.use(want[0])
		_check(tr("Done") == want[1], "language %s: %s" % [want[0], tr("Done")])
	Languages.use("de")
	_check(MidiMonitor.note_name(71) == "H4", "German: key B4 is called H4")
	TranslationServer.set_locale("en")


## Files with the old Dutch names must be taken over without losing anything.
func _test_legacy_files() -> void:
	print("-- old file names")
	var dir := "user://selftest_legacy"
	DirAccess.make_dir_recursive_absolute(dir + "/rapporten")
	var old := ConfigFile.new()
	old.set_value("klavier", "basis", Transform3D(Basis.IDENTITY, Vector3(1, 2, 3)))
	old.set_value("klavier", "bijstelling", Vector4(1, 2, 3, 4))
	old.save(dir + "/kalibratie.cfg")
	old = ConfigFile.new()
	old.set_value("oefenen", "wachten", false)
	old.set_value("oefenen", "tempo", 0.7)
	old.set_value("beeld", "weergave", 1)
	old.save(dir + "/instellingen.cfg")
	old = ConfigFile.new()
	old.set_value("beste", "a.mid", 91.5)
	old.save(dir + "/scores.cfg")
	for i in 2:   # running it twice must change nothing
		LegacyFiles.migrate(dir, dir)
	var c := ConfigFile.new()
	c.load(dir + "/calibration.cfg")
	_check(c.get_value("keyboard", "base", Transform3D.IDENTITY).origin == Vector3(1, 2, 3) and c.get_value("keyboard", "offset", Vector4.ZERO) == Vector4(1, 2, 3, 4), "calibration kept")
	c = ConfigFile.new()
	c.load(dir + "/settings.cfg")
	_check(c.get_value("practice", "wait", true) == false and c.get_value("practice", "tempo", 1.0) == 0.7 and c.get_value("view", "mode", 2) == 1, "settings kept")
	c = ConfigFile.new()
	c.load(dir + "/scores.cfg")
	_check(c.get_value("best", "a.mid", 0.0) == 91.5, "best scores kept")
	_check(DirAccess.dir_exists_absolute(dir + "/reports") and not FileAccess.file_exists(dir + "/kalibratie.cfg"), "reports moved, old files gone")
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir + "/reports")
	DirAccess.remove_absolute(dir)


## Choosing samples, and voices that start, ring on with the pedal and stop.
func _test_piano_sound() -> void:
	print("-- piano sound")
	var p := PianoSound.new()
	_check(p.load_samples(["user://no_such_folder"]) == 0 and not p.available(), "no samples: silent")
	p.enabled = true
	p.note_on(60, 80)   # must not crash
	p._samples = {60: {30: null, 90: null}, 63: {30: null, 90: null}}
	p._velocities = {60: [30, 90], 63: [30, 90]}
	var c := p.pick(61, 80)
	_check(c["note"] == 60 and c["velocity"] == 90 and absf(c["pitch"] - 1.0595) < 0.001 and c["db"] < 0.0, "nearest sample, tuned and slightly softer")
	_check(p.pick(62, 20)["note"] == 63 and p.pick(62, 20)["pitch"] < 1.0, "sample from above is tuned down")
	_check(PianoSound.needs_sound(["SL STUDIO MIDI 1"]) and not PianoSound.needs_sound(["CLP-230"]), "sound on by default only for silent keyboards")
	p.free()
	p = PianoSound.new()
	add_child(p)
	_check(p.load_samples(["res://piano"]) == 120 and p.available(), "all piano samples load")
	p.free()


## A calibration from another room must not leave the user without a menu.
func _test_input() -> void:
	print("-- keys and speed")
	var mm := MidiMonitor.new()   # not in the tree: opens nothing
	var ons := []
	mm.note_on.connect(func(n: int, _v: int, _c: int) -> void: ons.append(n))
	for press in 2:
		for ch in 2:
			mm._handle_on(60, 80, ch)
		mm._handle_on(64, 80, 0)
		for ch in 2:
			mm._handle_off(60, ch)
		mm._handle_off(64, 0)
	_check(ons == [60, 64, 60, 64], "a key sent on two channels counts once, repeated keys still count")
	mm.free()
	_check(is_equal_approx(PracticeSession.next_speed(0.95, true), 1.0) and is_equal_approx(PracticeSession.next_speed(1.05, false), 1.0)
		and is_equal_approx(PracticeSession.next_speed(0.9, true), 1.0) and is_equal_approx(PracticeSession.next_speed(1.1, false), 1.0), "the speed always stops at 100 %")


func _test_key_shape() -> void:
	print("-- shape of the keys")
	var free := true
	for v: Vector3 in PianoKeyboard.white_mesh(62).get_faces():
		if v.z < PianoKeyboard.WHITE_LENGTH / 2.0 - (PianoKeyboard.WHITE_LENGTH - PianoKeyboard.BLACK_LENGTH):
			for black: int in [61, 63]:
				free = free and absf(v.x + PianoKeyboard.key_center_x(62) - PianoKeyboard.key_center_x(black)) > PianoKeyboard.BLACK_WIDTH / 2.0
	_check(free, "white keys leave room for the black ones")


func _test_key_nav() -> void:
	print("-- menu on the piano keys")
	var nav := KeyNav.new()
	add_child(nav)
	nav.show_groups([["A", "", true, [[-14, "", "first"], [0, "", "middle"], [14, "", "last"]]], ["B", "", "on", [[30, "", "too far"]]]])
	_check(nav.keys == {36: "first", 60: "middle", 84: "last"} and KeyNav.PAUSE_KEYS == [21, 23], "keys that operate the menu are around the middle C")
	var got := []
	nav.pressed.connect(func(w: String) -> void: got.append(w))
	_check(nav.note_on(60) and not nav.note_on(61) and got == ["middle"], "only marked keys do something")
	nav.free()


func _test_devices() -> void:
	print("-- which piano")
	var file := "user://selftest_pianos.cfg"
	DirAccess.remove_absolute(file)
	_check(PianoDevices.id_of("SL STUDIO MIDI 1") == "SL STUDIO" and PianoDevices.id_of("CLP-230") == "CLP-230", "one name for all ports of a piano")
	var known := PianoDevices.profile("SL STUDIO MIDI 1", file)
	_check(known["high"] - known["low"] == 87 and not known["own_sound"] and not known["confirmed"], "SL88 is known, but asks once")
	_check(PianoDevices.profile("Something New", file).is_empty(), "a new one is unknown")
	PianoDevices.save("Something New MIDI 1", {"title": "Something New", "low": 36, "high": 96, "own_sound": true}, file)
	var again := PianoDevices.profile("Something New MIDI 2", file)
	_check(again["confirmed"] and again["low"] == 36 and again["high"] == 96 and again["own_sound"], "remembered next time")
	DirAccess.remove_absolute(file)
	_check(PianoDevices.plausible(36, 96) and not PianoDevices.plausible(60, 62) and not PianoDevices.plausible(37, 96), "nonsense is refused")
	var kb := PianoKeyboard.new()
	add_child(kb)
	kb.set_range(36, 96)
	KeyNav.update_pause_keys()
	var nav := KeyNav.new()
	add_child(nav)
	nav.show_groups([["A", "", true, [[-14, "", "first"], [0, "", "middle"], [14, "", "last"]]], ["B", "", "on", [[22, "", "too far"]]]])
	_check(kb._keys.size() == 61 and is_equal_approx(kb.total_width, 36 * PianoKeyboard.WHITE_WIDTH) and KeyNav.PAUSE_KEYS == [36, 38], "61 keys: smaller keyboard")
	_check(nav.keys == {36: "first", 60: "middle", 84: "last"}, "keys that operate the menu are around the middle C")
	var got := []
	nav.pressed.connect(func(w: String) -> void: got.append(w))
	_check(nav.note_on(60) and not nav.note_on(61) and got == ["middle"], "only marked keys do something")
	kb.set_range(21, 108)
	KeyNav.update_pause_keys()
	_check(kb._keys.size() == 88 and KeyNav.PAUSE_KEYS == [21, 23] and KeyNav.middle() == 60, "and back to 88")
	nav.free()
	kb.free()


func _test_key_visibility() -> void:
	print("-- visibility of the keys")
	var kb := PianoKeyboard.new()
	add_child(kb)
	var shown := func(alpha: float) -> Array:
		kb.base_alpha = alpha
		kb.set_hint(60, Color.RED, 1.0)
		kb.set_key(62, true)
		kb._process(0.0)
		return [kb._keys[60].visible, kb._keys[62].visible, kb._keys[64].visible]
	_check(shown.call(0.1) == [true, true, true], "thin: every key is there")
	_check(shown.call(0.0) == [true, true, false], "only lit: just the keys that light up")
	_check(shown.call(PianoKeyboard.HIDDEN) == [false, false, false], "off: nothing at all")
	kb.queue_free()


func _test_place() -> void:
	print("-- place of the keyboard")
	var main := load("res://scripts/main.gd")
	_check(main.within_reach(Vector3(0, 1.2, 0.5), Vector3(0, 0.75, 0), 1.6), "sitting at the piano: calibration is used")
	_check(main.within_reach(Vector3(0, 1.75, 0.5), Vector3(0, 0.75, 0), 1.6), "standing at the piano: calibration is used")
	_check(not main.within_reach(Vector3(0, 1.2, 0.5), Vector3(0.12, 2.99, -0.23), 1.6), "keyboard far above the head: not used")
	_check(not main.within_reach(Vector3(4, 1.2, 0), Vector3(0, 0.75, 0), 1.6), "keyboard in another room: not used")
	var head := Transform3D(Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, -0.4), Vector3(1, 1.2, 2))
	var ahead: Transform3D = main.ahead_of(head)
	_check(ahead.basis.y.is_equal_approx(Vector3.UP) and main.is_ahead(head, ahead * main.PANEL_AHEAD, 1.0), "the panel comes upright in front of the user")
	_check(not main.is_ahead(head, head.origin + head.basis.z, 35.0) and not main.is_ahead(head, ahead * Vector3(0.6, 0.5, -0.2), 35.0), "behind or beside the user: not in front")
	var room := Transform3D(Basis(Vector3.UP, 1.9), Vector3(0.4, 0.1, -1.3))
	var piano_at := Transform3D(Basis(Vector3.UP, 0.6), Vector3(1.2, 0.75, 1.6))
	_check((main.room_turn(head, room * head) * piano_at).is_equal_approx(room * piano_at), "view reset: the keys stay on the piano")
	_check(main.room_turn(head, head.translated(Vector3(0.01, 0, 0))) == Transform3D(), "an ordinary head movement is no reset")


## No page may need more room than the panel has, in any language.
func _test_page_sizes() -> void:
	print("-- everything fits on the panel")
	var before := TranslationServer.get_locale()
	for lang: String in ["en"] + Languages.codes().filter(func(c: String) -> bool: return c != "en"):
		TranslationServer.set_locale(lang)
		var ui := AppUI.new()
		add_child(ui)
		ui._setup_status.text = "That didn't work. Is the password right?"
		var too_big := []
		for page: String in ui._states:
			ui.show_state(page)
			for tab: String in (ui._tabs.keys() if page == "menu" else [""]):
				if tab != "":
					ui._show_tab(tab)
				for i in 3:
					await get_tree().process_frame
				var need: Vector2 = ui._states[page].get_combined_minimum_size()
				if need.x > AppUI.W or need.y > AppUI.H:
					too_big.append("%s %s needs %s" % [page, tab, need])
		_check(too_big.is_empty(), "%s: %s" % [lang, too_big])
		ui.free()
	TranslationServer.set_locale(before)


func _test_modifiers() -> void:
	print("-- modifiers")
	_check(NoteHighway.fade_alpha(0.9) == 1.0 and NoteHighway.fade_alpha(0.1) == 0.0, "fading notes: visible above, gone near the keys")
	var p := PianoSound.new()
	p.volume = 0.0
	_check(is_equal_approx(p.volume, 0.1), "volume never goes to silent by accident")
	p.free()
	var ui := AppUI.new()
	ui._show_tab("options")
	add_child(ui)
	ui.focus_step(1)
	_check(ui._focus != null and ui._focus.text == "Start", "without a pointer: begins at Start")
	var seen := {}
	for i in 60:
		ui.focus_step(1)
		seen[ui._focus] = true
	_check(seen.size() == ui._reachable(false).size(), "one key forward reaches every button (%d)" % seen.size())
	_check(ui._tabs["options"].visible and not ui._tabs["mods"].visible and not ui._seg["tab"]["mods"].button_pressed, "menu: one tab at a time")
	ui.free()
	NoteHighway.palette = NoteHighway.RAINBOW
	_check(NoteHighway.hand_color(0, false, 60) == NoteHighway.hand_color(1, false, 72) and NoteHighway.hand_color(0, false, 60) != NoteHighway.hand_color(0, false, 62), "rainbow: colour by note name, not by hand")
	NoteHighway.palette = 0


func _test_variants() -> void:
	print("-- level and length")
	var files: Array = load("res://scripts/main.gd").find_songs("res://songs")
	var fewest: Array[int] = []   # per song; 0 = something is wrong
	fewest.resize(files.size())
	_for_each(files.size(), func(at: int) -> void:
		var e: Dictionary = files[at]
		var ok := true
		var least := 999
		var full := MidiSong.load_file(e["path"])
		for level in 3:
			for length in 3:
				for hand: int in [1] if level == SongVariant.FULL else [0, 1]:   # -1 is the same as 1 here
					var s := MidiSong.load_file(e["path"])
					SongVariant.apply(s, level, length, hand)
					least = mini(least, s.notes.size())
					var sorted := true
					for i in range(1, s.notes.size()):
						sorted = sorted and s.notes[i]["start"] >= s.notes[i - 1]["start"] - 0.0001
					var fine := not s.notes.is_empty() and sorted
					if level == SongVariant.FULL and length == SongVariant.LONG and full.ends.is_empty():
						fine = fine and s.notes.size() == 2 * full.notes.size() and s.duration > 1.7 * full.duration
					if length == SongVariant.SHORT:
						fine = fine and s.duration <= full.duration + 0.01
					if level == SongVariant.EASY:
						for i in range(1, s.notes.size()):
							fine = fine and s.notes[i]["start"] - s.notes[i - 1]["start"] > PracticeSession.CHORD_WINDOW and s.notes[i]["hand"] == s.notes[0]["hand"]
					if not fine:
						print("     ", e["path"], " level ", level, " length ", length, " hand ", hand)
					ok = ok and fine
		fewest[at] = least if ok else 0)
	_check(fewest.min() > 0, "every song in every level and length (fewest notes: %d)" % fewest.min())
	var a := MidiSong.load_file(_song_path("03 Ode to Joy (Beethoven).mid"))
	SongVariant.apply(a, SongVariant.FULL, SongVariant.LONG)
	var secs: Array[int] = []
	var last: Array[int] = []
	for length in 3:
		var e := MidiSong.load_file(_song_path("04 Fur Elise (Beethoven).mid"))
		SongVariant.apply(e, SongVariant.FULL, length)
		secs.append(roundi(e.duration))
		last.append(e.notes[-1]["pitch"])
		if length == SongVariant.LONG:
			var m := ScoreModel.new()
			m.build(e, e.notes)
			var fast: Array = m.bars[52]["staves"][0]   # C5 G5 G4 G5 ... in 32nds
			_check(fast.size() == 12 and fast.all(func(v: Dictionary) -> bool: return v["dur"] == 0.5 and v["heads"].size() == 1), "sheet music shows 32nds one by one")
			var run: Array = m.bars[101]["staves"][0]
			_check(run.size() == 9 and run.all(func(v: Dictionary) -> bool: return v["dur"] == 1.0) and run.filter(func(v: Dictionary) -> bool: return v["three"]).size() == 3, "sheet music shows triplets")
	_check(secs[0] < 25 and secs[1] > 55 and secs[1] < 65 and secs[2] > 165, "a long song says where short and normal end: %s s" % [secs])
	_check(last.all(func(p: int) -> bool: return p % 12 == 9), "each of these lengths ends on the home note A")
	var half := a.notes.size() / 2
	_check(is_equal_approx(a.notes[half]["start"] - a.notes[0]["start"], a.ticks_to_seconds(a.last_tick) / 2.0) or a.notes[half]["pitch"] == a.notes[0]["pitch"], "long: the second time begins like the first")


func _test_points() -> void:
	print("-- points and bonus")
	var s := PracticeSession.new()
	var song := MidiSong.load_file(_song_path("00 C major scale (exercise).mid"))
	SongVariant.apply(song, SongVariant.EASY, SongVariant.LONG)
	s.load_song(song)
	s.wait_mode = true
	s.playing = true
	for i in 28:
		s.t = s.notes[i]["start"]
		s.note_on(s.notes[i]["pitch"], 80)
	_check(s.streak == 28 and s.mult == 8, "28 notes without a mistake: bonus x8")
	_check(s.points == 4 * 100 + 8 * 200 + 16 * 400, "points: %d" % s.points)
	s.note_on(22, 80)
	_check(s.streak == 0 and s.mult == 4 and s.best_streak == 28, "a mistake halves the bonus, the longest run is kept")


func _test_song_list() -> void:
	print("-- song list")
	_check(SongList.plain("Dvořák FÜR Fuer") == "dvorak fur fur", "search ignores accents and capitals")
	var same := ["J. S. Bach (1685-1750)", "Johann Sebastian Bach", "bach", "Bach, 1720"].map(SongList.surname)
	_check(same.all(func(n: String) -> bool: return n == "Bach") and SongList.surname("Johann Strauss Jr.") == "Strauss", "composers are grouped by surname")
	var ui := AppUI.new()
	add_child(ui)
	var l := ui.songs
	var list := []
	for i in 1000:
		list.append({"title": "Piece %d" % i, "composer": ["Franz Schubert", "Clara Schumann", ""][i % 3], "genre": "Romantic", "source": "A" if i < 10 else "B", "dur": "1:00", "best": ""})
	l.set_songs(list)
	l.set_grouping("composer")
	_check(l.groups() == ["Schubert", "Schumann", "Unknown"], "groups by composer, unknown ones last")
	l.open_group("Schumann")
	ui.set_selected(1, "", "")
	_check(l.neighbour(1) == 4 and l.neighbour(-1) == 997, "next and previous stay in the open group")
	_check(l._rows.size() == SongList.MAX_ROWS and l._rows.has(1), "a big group shows only part of its songs")
	ui.set_selected(500, "", "")
	_check(l.group == "Unknown" or l._rows.has(500), "the chosen song is always among them")
	l.pad.type("schub 99")
	_check(l._order == ([99, 399, 699, 990, 993, 996, 999] as Array[int]), "search finds title and composer: %s" % [l._order])
	l.pad.type("x")
	_check(l._order.is_empty() and l.neighbour(1) == 500, "nothing found: the song stays")
	for i in 40:
		l.pad.erase()
	_check(l.query == "" and l._rows.has(500), "without a search text the groups are back")
	l.set_grouping("source")
	_check(l.group == "B" and l.groups() == ["A", "B"], "grouped by source, open where the song is")
	l.open_group("B")
	_check(l.group == "" and l._rows.is_empty() and l.neighbour(1) == 501, "all closed: next goes through every song")
	ui.free()


func _test_sources() -> void:
	print("-- song sources")
	var ids := {"https://github.com/a/b.git": "github.com/a/b", "a/b": "github.com/a/b", "github.com/a/b/tree/main/midi": "github.com/a/b",
		"git@codeberg.org:x/y.git": "codeberg.org/x/y", "https://gitlab.com/g/sub/p/-/tree/main?x=1": "gitlab.com/g/sub/p",
		"https://git.example.org:8443/x/y/src/branch/main": "git.example.org:8443/x/y", "chopin": "", "a/../b": "", "x.y/z": "", "a/b c": "", "file:///etc/passwd": ""}
	var wrong := ids.keys().filter(func(a: String) -> bool: return GitHost.parse(a).get("id", "") != ids[a])
	_check(wrong.is_empty(), "addresses of repositories are understood %s" % [wrong])
	_check(GitHost.file_url({"kind": "github", "path": "a/b", "branch": "main"}, "x y/#1.mid") == "https://raw.githubusercontent.com/a/b/main/x%20y/%231.mid", "address of a single file")
	_check(GitHost.title_of("scores/Chopin_-_Nocturne.mxl") == "Chopin - Nocturne" and GitHost.title_of("songs/silent-night/song.mid") == "silent night", "titles from file names")
	var names := GitHost.names_from({"n": 1, "songs": [{"id": 7.0, "title": "Seven", "composer": null}, {"title": "P", "composer": "C", "path": "m/p.mid"}]}, ["x/7.mid", "x/7_2.mid", "m/p.mid", "q.mid"])
	_check(names == {"x/7.mid": ["Seven", ""], "x/7_2.mid": ["Seven (2)", ""], "m/p.mid": ["P", "C"]}, "titles from a collection's own list")

	# A stand-in for GitHub.
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var seen := []
	var state := {"limit": false, "polls": 0, "on": true}
	var serve := func() -> void:
		var open := []
		while state["on"]:
			if server.is_connection_available():
				open.append([server.take_connection(), ""])
			for c: Array in open.duplicate():
				c[0].poll()
				if c[0].get_available_bytes() > 0:
					c[1] += c[0].get_string(c[0].get_available_bytes())
				var length := 0
				if "Content-Length: " in c[1]:
					length = c[1].get_slice("Content-Length: ", 1).to_int()
				if not "\r\n\r\n" in c[1] or c[1].get_slice("\r\n\r\n", 1).length() < length:
					continue
				seen.append(c[1])
				var path: String = c[1].get_slice(" ", 1)
				var code := "200 OK"
				var extra := ""
				var body: Variant = {}
				if path.begins_with("/search"):
					body = {"total_count": 2, "items": [{"full_name": "a/songs", "default_branch": "main", "pushed_at": str(Time.get_ticks_usec()), "license": {"spdx_id": "CC0-1.0"}, "description": null},
						{"full_name": "a/program", "default_branch": "main", "pushed_at": str(Time.get_ticks_usec()), "license": null, "description": "no songs"}]}
				elif path.begins_with("/repos/a/songs/git/trees") or path.begins_with("/repos/a/program/git/trees"):
					body = {"tree": [{"path": "x/One.mid", "type": "blob", "mode": "100644", "size": 10}, {"path": "link.mid", "type": "blob", "mode": "120000", "size": 10},
						{"path": "huge.mid", "type": "blob", "mode": "100644", "size": 1 << 30}] if "songs" in path else [{"path": "main.c", "type": "blob", "mode": "100644", "size": 10}]}
				elif path == "/login/device/code":
					body = {"device_code": "d", "user_code": "ABCD-1234", "verification_uri": "https://github.com/login/device", "interval": 1, "expires_in": 20}
				elif path == "/login/oauth/access_token":
					state["polls"] += 1
					body = {"error": "authorization_pending"} if state["polls"] < 2 else {"access_token": "secret"}
				if state["limit"] and not path.begins_with("/login"):
					code = "403 Forbidden"
					extra = "X-RateLimit-Remaining: 0\r\nX-RateLimit-Reset: %d\r\n" % (int(Time.get_unix_time_from_system()) + 600)
				var bytes := JSON.stringify(body).to_utf8_buffer()
				c[0].put_data(("HTTP/1.1 %s\r\n%sContent-Length: %d\r\nConnection: close\r\n\r\n" % [code, extra, bytes.size()]).to_utf8_buffer() + bytes)
				c[0].disconnect_from_host()
				open.erase(c)
			await get_tree().process_frame
	serve.call()
	var ui := AppUI.new()
	add_child(ui)
	var page := ui.sources
	page.shelf = SongShelf.new()
	page.shelf.entries = {}
	page.shelf.sources = []
	ui.show_state("sources")
	page.start()
	page.host.logout()
	page.host.github_api = "http://127.0.0.1:%d" % server.get_local_port()
	page.host.github_login = page.host.github_api
	for i in 3:
		await get_tree().process_frame   # the tests before took one long frame, it would count as waiting for an answer
	await page.search("chopin")
	_check(page._box.get_child_count() == 1, "only repositories with songs are shown (%s)" % page._status.text)
	_check("q=chopin%20midi" in seen[0] and not "Authorization" in seen[0], "searches without a login")
	var r: Dictionary = await page.host.open(GitHost.parse("a/songs"), {"kind": "github", "branch": "main", "changed": "x", "licence": "", "text": ""})
	_check(r["files"].size() == 1 and r["files"][0]["title"] == "One", "no links and no huge files among the songs")
	var asked := seen.size()
	await page.host.open(GitHost.parse("a/songs"), {"kind": "github", "branch": "main", "changed": "x", "licence": "", "text": ""})
	_check(seen.size() == asked, "an unchanged repository is not asked for again")
	state["limit"] = true
	await page.search("bach")
	_check(page._box.get_child_count() == 0 and page.host.limit_until > Time.get_unix_time_from_system() + 500, "GitHub's limit: says until when")
	state["limit"] = false
	var codes := []
	var problem: String = await page.host.login(func(a: String, c: String) -> void: codes.append([a, c]), "client")
	_check(problem == "" and codes == [["github.com/login/device", "ABCD-1234"]] and page.host.is_logged_in(), "login with a code: %s" % problem)
	await page.search("bach")
	_check("Authorization: Bearer secret" in seen[-1], "the login is used for questions to GitHub")
	asked = seen.size()
	var elsewhere: Dictionary = await page.host._get_url("http://localhost:%d/x" % server.get_local_port(), 1000)
	_check(elsewhere["error"] != "" and seen.size() == asked, "only https, except for the stand-in")
	page.host.logout()
	_check(not FileAccess.file_exists(GitHost.TOKEN_FILE), "logging out removes the login")
	state["on"] = false

	# The shelf
	var repo := {"id": "github.com/a/songs", "path": "a/songs", "licence": "CC0-1.0"}
	var song_file: String = load("res://scripts/main.gd").find_songs("res://songs")[0]["path"]
	var e := SongShelf.check(FileAccess.get_file_as_bytes(song_file), "../../evil.mid", repo, "One", "Someone")
	_check(e["error"] == "" and not "/" in e["file"] and e["notes"] > 0, "a loaded song gets a file name of our own")
	_check(SongShelf.check("rubbish".to_utf8_buffer(), "b.mid", repo, "", "")["error"] != "", "something that is no song is not kept")
	page.shelf.add(repo, "../../evil.mid", e)
	page.shelf.sources.append(repo["id"])
	page.shelf.save()
	var again := SongShelf.new()
	_check(again.count(repo["id"]) == 1 and again.has(repo, "../../evil.mid"), "the shelf is kept")
	again.remove(repo["id"])
	_check(again.entries.is_empty() and not FileAccess.file_exists(SongShelf.DIR.path_join(e["file"])), "a source can be removed with its songs")
	ui.free()


func _test_music_xml() -> void:
	print("-- MusicXML")
	var note := func(step: String, octave: int, duration: int, staff: int, more := "") -> String:
		return "<note>%s<pitch><step>%s</step><octave>%d</octave></pitch><duration>%d</duration>%s<staff>%d</staff></note>" % ["<chord/>" if more == "chord" else "", step, octave, duration, more if more.begins_with("<") else "", staff]
	var xml := "<?xml version='1.0'?><score-partwise><work><work-title>T &amp; T</work-title></work><identification><creator type=\"composer\">Anna Magdalena</creator></identification><part id='P1'>"
	xml += "<measure number='0'><attributes><divisions>2</divisions><key><fifths>-1</fifths><mode>minor</mode></key><time><beats>3</beats><beat-type>4</beat-type></time><staves>2</staves></attributes><sound tempo='60'/>" + note.call("G", 4, 2, 1) + "</measure>"
	xml += "<measure number='1'><barline><repeat direction='forward'/></barline>" + note.call("C", 5, 6, 1, "<tie type='start'/>") + note.call("E", 5, 6, 1, "chord") + "<backup><duration>6</duration></backup>" + note.call("C", 3, 4, 2) + "<note><rest/><duration>2</duration><staff>2</staff></note></measure>"
	xml += "<measure number='2'><barline><ending number='1' type='start'/></barline>" + note.call("C", 5, 2, 1, "<tie type='stop'/>") + note.call("D", 5, 4, 1) + "<barline><ending number='1' type='stop'/><repeat direction='backward'/></barline></measure>"
	xml += "<measure number='3'><barline><ending number='2' type='start'/></barline>" + note.call("F", 5, 6, 1) + "<barline><ending number='2' type='discontinue'/></barline></measure></part></score-partwise>"
	var file := "user://test.musicxml"
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_string(xml)
	f.close()
	var s := MidiSong.load_file(file)
	var got := s.notes.map(func(n: Dictionary) -> Array: return [roundf(n["start"] * 10) / 10, roundf((n["end"] - n["start"]) * 10) / 10, n["pitch"], n["hand"]])
	# 60 beats a minute; the upbeat ends at the bar line at 3 s
	_check(got == [[2.0, 1.0, 67, 1], [3.0, 2.0, 48, 0], [3.0, 4.0, 72, 1], [3.0, 3.0, 76, 1], [7.0, 2.0, 74, 1],
		[9.0, 2.0, 48, 0], [9.0, 3.0, 72, 1], [9.0, 3.0, 76, 1], [12.0, 3.0, 77, 1]], "upbeat, chord, tie, two hands and a repeat with endings %s" % [got])
	_check(s.key_sig == -1 and s.key_minor and s.time_sig == Vector2i(3, 4) and s.composer == "Anna Magdalena", "key, time signature and composer")
	_check(MusicXml.info(xml.to_utf8_buffer())["title"] == "T & T", "title")
	var zip := ZIPPacker.new()
	zip.open("user://test.mxl")
	for part: Array in [["META-INF/container.xml", "<container><rootfiles><rootfile full-path=\"deep/score.xml\"/></rootfiles></container>"], ["deep/score.xml", xml]]:
		zip.start_file(part[0])
		zip.write_file(part[1].to_utf8_buffer())
		zip.close_file()
	zip.close()
	_check(MidiSong.load_file("user://test.mxl").notes.size() == s.notes.size() and MusicXml.zip_sizes("user://test.mxl")["deep/score.xml"] == xml.to_utf8_buffer().size(), "the same in a zip (.mxl)")
	var bomb := ZIPPacker.new()
	bomb.open("user://test.mxl")
	bomb.start_file("score.xml")
	var zeros := PackedByteArray()
	zeros.resize(MusicXml.MAX_BYTES + 1)
	bomb.write_file(zeros)
	bomb.close_file()
	bomb.close()
	_check(MidiSong.load_file("user://test.mxl").error != "", "a file that unpacks to something huge is refused")


func _test_next_keys() -> void:
	print("-- the keys to press next")
	var kb := PianoKeyboard.new()
	add_child(kb)
	var hw := NoteHighway.new(kb)
	kb.add_child(hw)
	var list: Array[Dictionary] = []
	for n: Array in [[0.0, 60, NoteHighway.HIT], [0.5, 64, NoteHighway.PENDING], [0.52, 67, NoteHighway.PENDING], [0.52, 40, NoteHighway.OTHER_HAND], [0.9, 72, NoteHighway.PENDING]]:
		list.append({"start": n[0], "end": n[0] + 0.3, "pitch": n[1], "hand": 1, "state": n[2]})
	hw.set_notes(list)
	_check(hw.next_notes(0.1, 0, 2.0).map(func(n: Dictionary) -> int: return n["pitch"]) == [64, 67], "the open chord, not what the app plays")
	var hints := hw.update_view(0.1, 0)
	_check(hints[64][1] > 0.7 and hints[67][1] > 0.7 and hints[72][1] <= 0.45, "they stand out from the ones after them")
	var plain := hw._mm.visible_instance_count
	hw.bonus = 8
	hw._next = [[60, 1, 0.1]]
	for i in 100:
		hw._process(0.02)
	var low := hw._sparks.map(func(s: Array) -> float: return s[0].y)
	_check(hw._sparks.size() > 5 and low.min() > hw._base_y - 0.01 and low.max() <= hw._base_y + 0.1, "with a bonus sparks trickle down as far as the key")
	hw.bonus = 1
	for i in 100:
		hw._process(0.02)
	_check(hw._sparks.is_empty(), "none without a bonus")
	var fn := FingerNumbers.new(kb, hw)
	kb.add_child(fn)
	for n in list:
		n["finger"] = 2
	fn._notes = list
	fn.on_keys = true
	fn.update(0.1, 0)
	var on := fn._labels.filter(func(l: Label3D) -> bool: return l.visible)
	_check(on.size() == 3 and on[0].position == fn.key_spot(64) and on[0].modulate.a == 1.0 and on[2].modulate.a < 0.5, "finger numbers on the keys, the later ones fainter")
	fn.on_keys = false
	fn.update(0.1, 0)
	_check(fn._labels[0].visible and fn._labels[0].position.z < -0.1 and fn._labels[2].modulate.a == 1.0, "or on the falling notes")
	hw.show_next = false
	hw.update_view(0.1, 0)
	_check(hw._mm.visible_instance_count == plain - 2, "nothing of it without lit keys")
	kb.free()


func _test_timing_popup() -> void:
	print("-- too early, perfect, too late")
	_check([-51.0, -50.0, 0.0, 50.0, 51.0].map(ComboBoard.judge) == [-1, 0, 0, 0, 1], "judged like the points")
	var b := ComboBoard.new(null)
	b.show_timing(90.0)
	b.show_timing(10.0)
	_check(b._timing == 1, "a chord: the note that was late counts")
	b._timing_age = 0.3
	b.show_timing(10.0)
	_check(b._timing == 0 and b._timing_age == 0.0, "the next note replaces it")
	b.free()


func _test_difficulty() -> void:
	print("-- difficulty")
	var of := {}
	for part: String in ["ode_to_joy", "fur_elise", "fantaisie"]:
		for f: Dictionary in load("res://scripts/main.gd").find_songs("res://songs"):
			if part in f["path"].get_file().to_lower().replace(" ", "_").replace("-", "_") and not of.has(part):
				of[part] = SongDifficulty.rate(MidiSong.load_file(f["path"]).notes)
	_check(of.size() == 3 and of["ode_to_joy"] <= 2 and of["fur_elise"] in [4, 5, 6] and of["fantaisie"] >= 9, "easy songs low, concert pieces high %s" % [of])
	_check(SongDifficulty.rate([]) == 0 and SongDifficulty.name_of(1) == "Very easy" and SongDifficulty.name_of(10) == "Very hard", "names of the ratings")


func _test_search_progress() -> void:
	print("-- progress of the search for the piano")
	var f := PianoFollower.new()
	f.state = PianoFollower.STARTING
	var start: Array = f.progress()
	f.state = PianoFollower.WAITING
	var now := Time.get_ticks_msec()
	f._poses = [[now - 400, Transform3D()], [now - 50, Transform3D(Basis(), Vector3(0.05, 0, 0))], [now, Transform3D()]]
	var moving: Array = f.progress()
	f._moved_at = -1000000
	f._poses = [[now - 400, Transform3D()], [now, Transform3D()]]
	var still: Array = f.progress()
	f._misses = 1
	var missed: Array = f.progress()
	f._misses = 0
	f._looks = [Transform3D()]
	var once: Array = f.progress()
	_check(moving[2] and missed[2] and not still[2] and start[0] < moving[0] and moving[0] < still[0] and still[0] < once[0] and once[0] < 1.0, "says when to keep still and gets on: %s" % [[start[0], moving[0], still[0], once[0]]])
	f.free()


func _test_wifi_piano() -> void:
	print("-- piano over Wi-Fi")
	var w := WifiPiano.new()
	add_child(w)
	w.set_process(false)
	var got := []
	var names := []
	w.message.connect(func(s: int, a: int, b: int) -> void: got.append([s, a, b]))
	w.device.connect(func(n: String) -> void: names.append(n))
	var rtp := func(seq: int, body: Array) -> PackedByteArray:
		return PackedByteArray([0x80, 0x61, seq >> 8, seq & 0xFF, 0, 0, 0, 0, 0, 0, 0, 9] + body)
	var ses := {"seq": -1}
	w.read_packet(rtp.call(65535, [0x03, 0x90, 60, 100]), ses)
	w.read_packet(rtp.call(0, [0x0A, 0x90, 64, 90, 0x81, 0x00, 67, 80, 0, 60, 0]), ses)      # several notes, running status, number wraps
	_check(got == [[0x90, 60, 100], [0x90, 64, 90], [0x90, 67, 80], [0x90, 60, 0]], "RTP-MIDI notes %s" % [got])
	got.clear()
	w.read_packet(rtp.call(0, [0x03, 0x90, 1, 1]), ses)
	w.read_packet(rtp.call(1, [0x0F, 0x90, 1, 1]), ses)
	w.read_packet(rtp.call(2, [0x08, 0xF0, 1, 2, 0xF7, 0, 0xB0, 64, 127]), ses)
	_check(got == [[0xB0, 64, 127]], "repeated and broken packets do nothing, system exclusive is skipped %s" % [got])
	got.clear()
	# Packet 3 was lost: 64 released, 72 pressed, pedal up. The journal of packet 4 tells.
	var journal := [0x20, 0, 2, 0x00, 11 + 1, 0x48, 0x00, 64, 0, 0x01, 0x88, 72, 0x80 | 77, 0x80, 0]
	journal[4] = journal.size() - 3
	w.read_packet(rtp.call(4, [0x43, 0x90, 76, 50] + journal), ses)
	_check([0xB0, 64, 0] in got and [0x80, 64, 0] in got and [0x90, 72, 77] in got and got[-1] == [0x90, 76, 50] and got.size() == 4, "what was lost comes from the journal %s" % [got])
	got.clear()
	w._gone()
	_check(got.size() == 3 and got.all(func(m: Array) -> bool: return m[0] == 0x80), "connection lost: nothing keeps sounding %s" % [got])
	for i in 400:      # rubbish must not crash it
		var b := PackedByteArray()
		for k in randi_range(0, 60):
			b.append(randi() & 0xFF)
		w.read_packet(PackedByteArray([0x80, 0x61, (10 + i) >> 8, (10 + i) & 0xFF, 0, 0, 0, 0, 0, 0, 0, 9]) + b, ses)
		w._session_command(w._data, PackedByteArray([0xFF, 0xFF]) + b, "127.0.0.1", 9)
	_check(true, "rubbish is survived")
	var where := []
	w.output.connect(func(headset: bool) -> void: where.append(headset))
	var phone := {"state": "socket", "sound": "phone", "name": "SL STUDIO", "out": PackedByteArray()}
	w._clients.append(phone)
	w._choose_output()
	w.pass_note(60, 90, true)
	w.pass_note(62, 80, false)
	_check(where == [false] and phone["out"].slice(2).get_string_from_utf8() == "note 62 80", "sound on the phone: only the app's notes are sent, its own keys it plays itself")
	phone["sound"] = "both"
	w._choose_output()
	w._clients.clear()
	w._choose_output()
	_check(where == [false, true, true], "without the phone the headset plays again")
	w.free()
	var p := PianoSound.new()
	var out := []
	p.struck.connect(func(n: int, v: int, own: bool) -> void: out.append([n, v, own]))
	p.note_on(60, 90, 0)
	p.enabled = true
	p.note_on(60, 90, 0)
	p.play(64, 70)
	p.note_off(64)
	_check(out == [[60, 90, true], [64, 70, false], [64, 0, false]], "notes for the phone %s" % [out])
	p.free()
	var m := MidiMonitor.new()
	var notes := []
	m.note_on.connect(func(n: int, v: int, _c: int) -> void: notes.append([n, v]))
	m.note_off.connect(func(n: int, _c: int) -> void: notes.append(n))
	m.set_network_device("SL STUDIO")
	m.network_message(0x90, 60, 99)
	m.network_message(0x90, 60, 0)
	_check(notes == [[60, 99], 60] and m.devices == PackedStringArray(["SL STUDIO"]), "a piano on the network is like any other")
	m.free()


func _fingers(pitches: Array, hand: int) -> String:
	var notes := []
	for i in pitches.size():
		notes.append({"pitch": pitches[i], "start": i * 0.5, "end": i * 0.5 + 0.48, "hand": hand})
	var s := ""
	for f in Fingering.compute(notes):
		s += str(f)
	return s


func _test_fingering() -> void:
	print("-- fingering")
	_check(_fingers([60, 62, 64, 65, 67, 65, 64, 62, 60], 1) == "123454321", "five notes, right hand")
	_check(_fingers([48, 50, 52, 53, 55, 53, 52, 50, 48], 0) == "543212345", "five notes, left hand")
	var ok := true
	for root in [60, 55, 62, 57, 64]:   # C, G, D, A, E major over two octaves
		var scale := []
		for i in 15:
			scale.append(root + [0, 2, 4, 5, 7, 9, 11][i % 7] + 12 * (i / 7))
		ok = ok and _fingers(scale, 1) == "123123412312345"
	_check(ok, "major scales, right hand, as every method teaches them")
	_check(_fingers([64, 64, 65, 67, 67, 65, 64, 62, 60, 60, 62, 64, 64, 62, 62], 1) == "334554321123322", "Ode to Joy")
	var files: Array = load("res://scripts/main.gd").find_songs("res://songs")
	var good: Array[bool] = []
	good.resize(files.size())
	_for_each(files.size(), func(at: int) -> void:
		var song := MidiSong.load_file(files[at]["path"])
		var f := Fingering.compute(song.notes)
		var none := {}   # a hand has no finger for the sixth note of a chord
		for hand in 2:
			for g: Dictionary in Fingering._groups(song.notes, hand):
				if g["all"] > 5:
					none[hand] = none.get(hand, 0) + g["all"] - 5
		good[at] = f.size() == song.notes.size() and Array(f).all(func(x: int) -> bool: return x >= 0 and x <= 5) \
			and f.count(0) == none.get(0, 0) + none.get(1, 0))
	_check(not false in good, "every note of every song gets a finger (up to five in a chord)")
