class_name MidiSong
extends RefCounted
## Reads a Standard MIDI File (.mid, format 0 and 1) and converts it to
## notes in seconds, ready to practise.
##
## Every note is a Dictionary:
##   pitch (int), start (float s), end (float s), vel (int), track (int),
##   channel (int), hand (0 = left, 1 = right)
## Pedal: `pedal` is a list of [time_s, pressed_bool] (CC64, threshold 64).

var title := ""
var composer := ""                   # from a text "Composer: ..." in the file, or the brackets in its name
var source := ""                     # from a text "Source: ..."
var path := ""
var notes: Array[Dictionary] = []   # sorted by start, then pitch
var pedal: Array = []                # [[t, down], ...]
var duration := 0.0
var error := ""
var track_count := 0
var hand_rule := ""                  # how left/right hand was determined
# For the score (only read by the score layer):
var time_sig := Vector2i(4, 4)       # from FF 58, default 4/4
var key_sig := -99                   # FF 59: number of sharps (+) or flats (-); -99 = unknown
var key_minor := false
var last_tick := 0
## Markers "Short" and "Normal" (FF 06): where these lengths of a long song end, in ticks.
var ends := {}

## Tempo at the start, in quarter notes per minute.
func bpm() -> float:
	return 60000000.0 / _tempo[0][1] if not _tempo.is_empty() else 120.0


var _tempo: Array = []               # [[tick, us_per_quarter], ...]
var _division := 480
var _smpte_fps := 0.0
var _smpte_tpf := 0


static func load_file(file_path: String) -> MidiSong:
	var s := MidiSong.new()
	s.path = file_path
	s.title = file_path.get_file().get_basename()
	# Don't show the "01 " prefix (sort number).
	var rx := RegEx.create_from_string("^\\d+\\s+")
	s.title = rx.sub(s.title, "")
	var brackets := RegEx.create_from_string("\\(([^()]*)\\)$").search(s.title)
	if brackets != null and brackets.get_string(1) != "exercise":
		s.composer = brackets.get_string(1)
	if MusicXml.is_score(file_path):
		MusicXml.read(file_path, s)
		return s
	var bytes := FileAccess.get_file_as_bytes(file_path)
	if bytes.is_empty():
		s.error = "cannot read the file"
		return s
	s.parse(bytes)
	return s


func parse(b: PackedByteArray) -> void:
	if b.size() < 14 or b.slice(0, 4).get_string_from_ascii() != "MThd":
		error = "not a MIDI file (MThd missing)"
		return
	var hlen := _u32(b, 4)
	var fmt := _u16(b, 8)
	var ntrk := _u16(b, 10)
	var div := _u16(b, 12)
	if fmt > 1:
		error = tr("MIDI format %d is not supported") % fmt
		return
	if div & 0x8000:
		var fps_code := 256 - ((div >> 8) & 0xFF)
		_smpte_fps = 29.97 if fps_code == 29 else float(fps_code)
		_smpte_tpf = div & 0xFF
	else:
		_division = maxi(div, 1)

	var pos := 8 + hlen
	var raw_events: Array = []   # [tick, track, status, d1, d2]
	var t_index := 0
	while pos + 8 <= b.size() and t_index < ntrk:
		var id := b.slice(pos, pos + 4).get_string_from_ascii()
		var length := _u32(b, pos + 4)
		pos += 8
		if id != "MTrk":
			pos += length
			continue
		_parse_track(b, pos, mini(pos + length, b.size()), t_index, raw_events)
		pos += length
		t_index += 1
	track_count = t_index
	if _tempo.is_empty():
		_tempo.append([0, 500000])
	_tempo.sort_custom(func(a, c): return a[0] < c[0])
	_build_notes(raw_events)


func _parse_track(b: PackedByteArray, pos: int, end: int, track: int, out: Array) -> void:
	var tick := 0
	var running := 0
	while pos < end:
		var r := _vlq(b, pos)
		tick += r[0]
		pos = r[1]
		if pos >= end:
			break
		var status := b[pos]
		if status == 0xFF:
			var mtype := b[pos + 1]
			var lr := _vlq(b, pos + 2)
			var mlen: int = lr[0]
			var mpos: int = lr[1]
			if mtype == 0x58 and mlen >= 2 and tick == 0:
				time_sig = Vector2i(b[mpos], 1 << b[mpos + 1])
			elif mtype == 0x59 and mlen >= 2 and key_sig == -99:
				var sf := b[mpos]
				key_sig = sf - 256 if sf > 127 else sf
				key_minor = b[mpos + 1] == 1
			elif mtype == 0x01 and tick == 0:
				var text := b.slice(mpos, mpos + mlen).get_string_from_utf8()
				if text.begins_with("Composer: "):
					composer = text.trim_prefix("Composer: ")
				elif text.begins_with("Source: "):
					source = text.trim_prefix("Source: ")
			elif mtype == 0x06:
				var mark := b.slice(mpos, mpos + mlen).get_string_from_ascii()
				if mark in ["Short", "Normal"] and tick > 0:
					ends[mark] = tick
			if mtype == 0x51 and mlen == 3:
				_tempo.append([tick, (b[mpos] << 16) | (b[mpos + 1] << 8) | b[mpos + 2]])
			elif mtype == 0x2F:
				pos = end
				break
			pos = mpos + mlen
			continue
		if status == 0xF0 or status == 0xF7:
			var sr := _vlq(b, pos + 1)
			pos = sr[1] + sr[0]
			continue
		var d_pos := pos
		if status & 0x80:
			running = status
			d_pos = pos + 1
		else:
			status = running
		if status == 0:
			break   # broken file
		var kind := status & 0xF0
		var n_data := 1 if (kind == 0xC0 or kind == 0xD0) else 2
		if d_pos + n_data > end:
			break
		var d1 := b[d_pos]
		var d2 := b[d_pos + 1] if n_data == 2 else 0
		pos = d_pos + n_data
		if kind == 0x80 or kind == 0x90 or (kind == 0xB0 and d1 == 64):
			out.append([tick, track, status, d1, d2])


func ticks_to_seconds(tick: int) -> float:
	if _smpte_tpf > 0:
		return tick / (_smpte_fps * _smpte_tpf)
	var sec := 0.0
	var last_tick := 0
	var us := 500000
	for t in _tempo:
		if t[0] >= tick:
			break
		sec += (t[0] - last_tick) * us / 1000000.0 / _division
		last_tick = t[0]
		us = t[1]
	sec += (tick - last_tick) * us / 1000000.0 / _division
	return sec


func _build_notes(events: Array) -> void:
	events.sort_custom(func(a, c): return a[0] < c[0] if a[0] != c[0] else a[1] < c[1])
	var open := {}   # "track:chan:pitch" -> Array of open notes
	var last_tick := 0
	var pedal_down := false
	var track_notes := {}   # track -> count
	var chan_set := {}
	for e in events:
		var tick: int = e[0]
		var track: int = e[1]
		var status: int = e[2]
		var kind := status & 0xF0
		var ch := status & 0x0F
		last_tick = maxi(last_tick, tick)
		if kind == 0xB0:
			var down: bool = e[4] >= 64
			if down != pedal_down:
				pedal_down = down
				pedal.append([ticks_to_seconds(tick), down])
			continue
		if ch == 9:
			continue   # skip the drum channel (10)
		var pitch: int = e[3]
		var vel: int = e[4]
		var key := "%d:%d:%d" % [track, ch, pitch]
		if kind == 0x90 and vel > 0:
			var n := {"pitch": pitch, "start_tick": tick, "end_tick": -1, "vel": vel,
				"track": track, "channel": ch, "hand": 1}
			if not open.has(key):
				open[key] = []
			open[key].append(n)
			notes.append(n)
			track_notes[track] = int(track_notes.get(track, 0)) + 1
			chan_set[ch] = true
		else:
			if open.has(key) and not open[key].is_empty():
				var n: Dictionary = open[key].pop_front()
				n["end_tick"] = tick
	for n in notes:
		if n["end_tick"] < 0:
			n["end_tick"] = last_tick
		n["start"] = ticks_to_seconds(n["start_tick"])
		n["end"] = maxf(ticks_to_seconds(n["end_tick"]), n["start"] + 0.05)
		# start_tick/end_tick are kept for the score.
	notes.sort_custom(func(a, c): return a["start_tick"] < c["start_tick"] if a["start_tick"] != c["start_tick"] else a["pitch"] < c["pitch"])
	_assign_hands(track_notes)
	self.last_tick = last_tick
	for n in notes:
		duration = maxf(duration, n["end"])
	if notes.is_empty():
		error = "no notes found"


## Determines left or right hand. Two or more tracks with notes: the track
## with the highest average pitch is the right hand; of two tracks the other
## one is the left hand, however high it plays. One track: split
## per chord around middle C (note < 60 = left).
func _assign_hands(track_notes: Dictionary) -> void:
	if track_notes.size() >= 2:
		var avg := {}
		for t in track_notes.keys():
			avg[t] = 0.0
		for n in notes:
			avg[n["track"]] += n["pitch"]
		for t in avg.keys():
			avg[t] /= float(track_notes[t])
		var best_t = avg.keys()[0]
		for t in avg.keys():
			if avg[t] > avg[best_t]:
				best_t = t
		for n in notes:
			if n["track"] == best_t:
				n["hand"] = 1
			else:
				n["hand"] = 1 if track_notes.size() > 2 and avg[n["track"]] >= 64.0 else 0
		hand_rule = "per track (%d tracks)" % track_notes.size()
	else:
		for n in notes:
			n["hand"] = 0 if n["pitch"] < 60 else 1
		hand_rule = "split at middle C"


func ticks_per_quarter() -> int:
	return _division


## Seconds -> tick (inverse of ticks_to_seconds), for the score cursor.
func seconds_to_ticks(sec: float) -> float:
	if _smpte_tpf > 0:
		return sec * _smpte_fps * _smpte_tpf
	var acc := 0.0
	var last := 0
	var us := 500000
	for tp in _tempo:
		var seg: float = (tp[0] - last) * us / 1000000.0 / _division
		if acc + seg >= sec:
			break
		acc += seg
		last = tp[0]
		us = tp[1]
	return last + (sec - acc) * 1000000.0 / us * _division


static func _u16(b: PackedByteArray, p: int) -> int:
	return (b[p] << 8) | b[p + 1]


static func _u32(b: PackedByteArray, p: int) -> int:
	return (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3]


static func _vlq(b: PackedByteArray, p: int) -> Array:
	var v := 0
	for i in 4:
		if p >= b.size():
			break
		var c := b[p]
		p += 1
		v = (v << 7) | (c & 0x7F)
		if c & 0x80 == 0:
			break
	return [v, p]
