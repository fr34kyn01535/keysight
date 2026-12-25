extends Node3D
## KeySight: learn to play the piano on your own piano, with the Steam Frame.
##
## Falling notes on the real keys (passthrough), wait mode, tempo,
## practice per hand, MIDI files, feedback per note, a results card
## and automatic calibration by pressing real keys.
##
## Controls
##   Controller: point at the panel and pull the trigger. Stick = scroll.
##     A/X = start/pause, B/Y = restart.
##   Without a controller (hands on the piano):
##     middle pedal (sostenuto)         = start / pause / restart
##     lowest A (A0) / lowest B (B0)    = previous / next song (in the menu)
##     In wait mode the clock starts on the first correct key.
##   PC: mouse on the panel, space start/pause, left/right song, up/down
##     tempo, W wait, H hand, R restart, B -5 s, K calibrate, P passthrough.

const SONG_DIRS := ["res://songs"]
const OWN_SONGS := "My songs"   # category of files that are not in a subfolder
const PREVIEW_SECONDS := 15.0
const CALIB_FILE := "user://calibration.cfg"
const SETTINGS_FILE := "user://settings.cfg"
const SCORES_FILE := "user://scores.cfg"
const DIAG_FILE := "user://keysight_diagnostics.txt"
const KEY_ALPHAS := [0.10, 0.35, 1.0, 0.0, PianoKeyboard.HIDDEN]
const KEY_ALPHA_NAMES := ["thin", "faint", "solid", "only lit", "off"]
const COLOR_OK := Color(0.24, 0.86, 0.59, 0.95)
const COLOR_BAD := Color(1.0, 0.25, 0.25, 0.95)
const SCREEN_W := 0.90
const SCREEN_H := 0.36

var xr: XRInterface
var xr_active := false
var passthrough_on := false

var origin: XROrigin3D
var camera: XRCamera3D
var hands := {}            # &"left"/&"right" -> XRController3D
var dots := {}             # hand -> yellow dot
const MODIFIERS := ["accompany", "no_hints", "strict", "loop"]
var mods := {}             # modifier -> on
var preview_on := true     # play the start of a song when it is chosen
var _preview_t := INF      # s since the preview began (negative: about to begin)
var _preview_i := 0
var _preview_silent := false   # only to show the look
var _preview_notes: Array = []  # [pitch, end]
var _app_notes: Array = [] # [pitch, end]: notes of the other hand the app is playing
var _hand_live := {}       # hand -> controller is switched on and tracked
var _hand_pose := {}       # hand -> [last pose, time of its last change]
var rays := {}             # hand -> MeshInstance3D
var cursor: MeshInstance3D
var keyboard: PianoKeyboard
var highway: NoteHighway
var screen: VrScreen
var ui: AppUI
var midi: MidiMonitor
var piano: PianoSound
var _sound_chosen := false   # the user pressed the Sound button; otherwise it depends on the keyboard
var session := PracticeSession.new()
var calibrator := AutoCalibrator.new()
var world_env: WorldEnvironment

var songs: Array[String] = []
var song_meta: Array = []        # [{title, dur, notes, error}]
var song_index := 0
var shelf := SongShelf.new()
var wifi := WifiPiano.new()
var _wifi_page := false          # its explanation is shown
const LOADED_SONGS := "Loaded songs"
var _own_count := 0              # songs that don't come from a song source
var key_alpha_i := 0
var ui_state := "menu"
var calibrating := false
var fine_tune := false
var _calib_base := Transform3D.IDENTITY
var _calib_before := Transform3D.IDENTITY
var _offset := Vector4.ZERO      # x, y (height), z, yaw (degrees)
var _has_calib := false
var _check_place := true       # look again whether the keyboard is within reach
var _front := 35.0               # the panel comes in front of the user if it is further off than this (degrees); <0 = leave it
var _head_was := Transform3D()   # to see how far a reset of the view moved everything
var _reset_until := 0            # a reset was announced: it takes effect within this time
var _keys_placed := false
var _away := false             # calibrated for another place: shown in front of the user for now
var _start_msec := 0
var _hint_notes := {}
var _trigger_msec := {}
var _hand_hist := {}             # hand -> [[msec, pos], ...]
var _pointer_hand: StringName = &""
var _pointer_px := Vector2(-1, -1)
var _sostenuto_down := false
var _diag_text := ""
var _calib_msg := ""
var _hud_timer := 0.0
var _demo := false
var _song_info := ""


func _ready() -> void:
	_start_msec = Time.get_ticks_msec()
	var args := OS.get_cmdline_user_args()
	Languages.load_all()
	if "--selftest" in args:
		set_process(false)
		var st: Node = load("res://scripts/selftest.gd").new()
		add_child(st)
		return
	LegacyFiles.migrate("user://", OS.get_executable_path().get_base_dir())
	_init_language(args)
	_setup_xr()
	_build_scene()
	midi = MidiMonitor.new()
	midi.name = "MidiMonitor"
	piano = PianoSound.new()
	add_child(piano)
	_log("[sound] %d piano samples" % piano.load_samples([OS.get_executable_path().get_base_dir().path_join("piano"), "res://piano"]))
	midi.note_on.connect(func(note: int, vel: int, ch: int) -> void:
		if not (key_nav.visible and key_nav.keys.has(note)):   # keys that operate the menu are silent
			piano.note_on(note, vel, ch))   # first, so the sound isn't delayed by the drawing
	midi.note_off.connect(piano.note_off)
	midi.control_change.connect(piano.control_change)
	midi.note_on.connect(_on_note_on)
	midi.note_off.connect(_on_note_off)
	midi.control_change.connect(_on_cc)
	midi.raw_event.connect(_on_raw_midi)
	wifi.message.connect(midi.network_message)
	wifi.device.connect(func(device_name: String) -> void:
		_log("[wifi] piano: %s" % (device_name if device_name != "" else "gone, " + wifi.why))
		midi.set_network_device(device_name)
		if _wifi_page:
			_show_wifi())
	wifi.samples = piano.files
	wifi.output.connect(func(headset: bool) -> void: piano.here = headset)
	piano.struck.connect(wifi.pass_note)
	piano.silenced.connect(wifi.tell.bind("stop"))
	add_child(wifi)
	midi.devices_changed.connect(_on_devices_changed)
	add_child(midi)
	session.finished.connect(_on_finished)
	_scan_songs()
	_load_settings()
	_layout_screen()
	_load_calibration()
	# Test options: -- --song <no> --nowait --state <name>
	var si := args.find("--song")
	if si >= 0 and si + 1 < args.size():
		song_index = int(args[si + 1]) - 1
	if "--nowait" in args:
		session.set_wait_mode(false)
	_select_song(song_index)
	_refresh_options()
	if xr_active:
		# The XR session only runs after a few frames: read/set the refresh rate then.
		get_tree().create_timer(2.0).timeout.connect(func() -> void:
			_log("[hz] available: %s, now %.0f Hz" % [_refresh_rates(), _current_rate()])
			if _wanted_rate > 0.0:
				_apply_refresh_rate(_wanted_rate)
			_refresh_options())
	_refresh_diagnostics()
	_save_diagnostics()
	_set_state("menu")
	_setup_follower()
	if xr_active or not midi.devices.is_empty():
		_next_step()
	if "--demo" in args:
		_demo = true
		_log("[demo] plays the song by itself, with small mistakes")
		_start_lesson()
	var st_i := args.find("--state")
	if st_i >= 0 and st_i + 1 < args.size():
		_test_state(args[st_i + 1])
	var shot := args.find("--shot")
	if shot >= 0 and shot + 2 < args.size():
		# --shot <path.png> <seconds>: take a screenshot and quit (for tests).
		var path := args[shot + 1]
		get_tree().create_timer(float(args[shot + 2])).timeout.connect(func() -> void:
			get_viewport().get_texture().get_image().save_png(path)
			screen.viewport.get_texture().get_image().save_png(path.get_basename() + "_ui.png")
			_log("[shot] " + path)
			get_tree().quit())


# ---------------------------------------------------------------- XR / scene

func _setup_xr() -> void:
	xr = XRServer.find_interface("OpenXR")
	if xr and xr.is_initialized():
		xr_active = true
		get_viewport().use_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		_set_passthrough(true)
		xr.session_focussed.connect(_on_put_on)
		xr.pose_recentered.connect(func() -> void:
			_log("[place] view reset by the headset")
			_reset_until = Time.get_ticks_msec() + 1500
			_front = 35.0
			_on_put_on())
	else:
		print("[KeySight] No OpenXR, desktop mode.")


func _set_passthrough(on: bool) -> void:
	if not xr_active:
		passthrough_on = false
		return
	var modes: Array = xr.get_supported_environment_blend_modes()
	if on and XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in modes:
		xr.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
		get_viewport().transparent_bg = true
		passthrough_on = true
	else:
		xr.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_OPAQUE
		get_viewport().transparent_bg = false
		passthrough_on = false
	if world_env:
		world_env.environment.background_mode = Environment.BG_CLEAR_COLOR if passthrough_on else Environment.BG_COLOR


func _build_scene() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR if passthrough_on else Environment.BG_COLOR
	env.background_color = Color(0.05, 0.06, 0.08)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.8, 0.8)
	world_env = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	RenderingServer.set_default_clear_color(Color(0, 0, 0, 0))

	origin = XROrigin3D.new()
	add_child(origin)
	camera = XRCamera3D.new()
	origin.add_child(camera)
	for h in [&"left", &"right"]:
		var c := XRController3D.new()
		c.tracker = StringName(String(h) + "_hand")
		c.pose = &"aim"
		origin.add_child(c)
		c.button_pressed.connect(_on_button.bind(h))
		_add_pointer(c, h)
		hands[h] = c
		_hand_hist[h] = []
	cursor = _sphere(0.007, Color(0.24, 0.86, 0.59))
	cursor.visible = false
	add_child(cursor)

	keyboard = PianoKeyboard.new()
	keyboard.name = "PianoKeyboard"
	add_child(keyboard)
	keyboard.base_alpha = KEY_ALPHAS[key_alpha_i]
	highway = NoteHighway.new(keyboard)
	highway.name = "NoteHighway"
	keyboard.add_child(highway)
	key_nav = KeyNav.new()
	key_nav.pressed.connect(_on_key_nav)
	keyboard.add_child(key_nav)
	finger_numbers = FingerNumbers.new(keyboard, highway)
	keyboard.add_child(finger_numbers)

	# Panel above the music stand, tilted slightly towards the eyes.
	screen = VrScreen.new(SCREEN_W, SCREEN_H)
	screen.name = "Screen"
	_layout_screen()
	keyboard.add_child(screen)
	ui = AppUI.new()
	screen.add_ui(ui)
	ui.action.connect(_on_ui)
	notice = PlaceNotice.new(ui.theme)
	camera.add_child(notice)

	if not xr_active:
		keyboard.position = Vector3(0, 0.75, -0.55)
		camera.position = Vector3(0, 1.32, 0.12)
		camera.look_at(Vector3(0, 1.08, -0.75))
		camera.fov = 78


func _sphere(r: float, color: Color) -> MeshInstance3D:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	m.no_depth_test = true
	m.render_priority = 8
	s.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = s
	return mi


func _add_pointer(ctrl: XRController3D, hand: StringName) -> void:
	# Yellow dot = measuring point for calibration.
	var dot := _sphere(0.006, Color(1, 0.9, 0.1))
	dot.visible = false
	ctrl.add_child(dot)
	dots[hand] = dot
	var box := BoxMesh.new()
	box.size = Vector3(0.0018, 0.0018, 1.0)
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.albedo_color = Color(0.24, 0.86, 0.59, 0.55)
	box.material = rm
	var ray := MeshInstance3D.new()
	ray.mesh = box
	ray.visible = false
	ctrl.add_child(ray)
	rays[hand] = ray


## SteamVR can start with another room origin (headset moved to another room,
## recentred, new map). The saved place is then metres away and nothing would
## be visible, so the keyboard and the panel come to the user instead. The
## calibration is kept, and used again as soon as it is within reach.
func _update_place() -> void:
	var head := XRServer.get_tracker(&"head") as XRPositionalTracker
	var pose := head.get_pose(&"default") if head else null
	if pose == null or not pose.has_tracking_data:
		return
	_check_reset()
	_place_keys()
	if _front >= 0.0:
		_panel_to_front(_front)
		_front = -1.0


## Holding the Steam button turns the room so that ahead is where the user looks. The piano
## didn't move, so what is known about its place is turned along.
func _check_reset() -> void:
	var head := camera.global_transform
	var was := _head_was
	_head_was = head
	if was == Transform3D() or Time.get_ticks_msec() > _reset_until:
		return
	var turn := room_turn(was, head)
	if turn == Transform3D():
		return
	_reset_until = 0
	_front = 35.0
	_check_place = true
	if _has_calib:
		_calib_base = turn * _calib_base
		_save_calibration()
	_calib_before = turn * _calib_before
	keyboard.global_transform = turn * keyboard.global_transform
	_log("[place] the room moved by %.2f m and %.0f degrees" % [head.origin.distance_to(was.origin), rad_to_deg(turn.basis.get_euler().y)])


## How the room moved, if the head jumped from one picture to the next; else the identity.
static func room_turn(was: Transform3D, now: Transform3D) -> Transform3D:
	var a := was.basis.orthonormalized()
	var b := now.basis.orthonormalized()
	var yaw := (b * a.inverse()).get_euler().y
	if was.origin.distance_to(now.origin) < 0.08 and absf(yaw) < deg_to_rad(6.0):
		return Transform3D()
	var turn := Basis(Vector3.UP, yaw)
	return Transform3D(turn, now.origin - turn * was.origin)


## Upright, facing where this head looks, with the keys at playing height.
static func ahead_of(head: Transform3D) -> Transform3D:
	var fwd := -head.basis.z
	if absf(fwd.y) > 0.9 * fwd.length():     # looking straight down or up: the top of the head tells
		fwd = head.basis.y * -signf(fwd.y)
	fwd.y = 0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	return Transform3D(Basis.looking_at(fwd, Vector3.UP), head.origin + fwd * 0.45 + Vector3.DOWN * 0.45)


const PANEL_AHEAD := Vector3(0, 0.38, -0.30)   # from ahead_of: 75 cm away, its middle just below the eyes


## The panel belongs above the keys. Only while they are somewhere else, or not found yet, it
## comes to the user; the keys stay on the piano.
func _panel_to_front(tolerance: float) -> void:
	if _dock_tween:
		_dock_tween.kill()
	_layout_screen()
	var head := camera.global_transform
	if is_ahead(head, screen.global_position, tolerance):
		return
	screen.top_level = true
	screen.global_transform = ahead_of(head) * Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-5.0)), PANEL_AHEAD)
	_log("[place] panel in front of the user")


var _dock_tween: Tween


## The place of the piano is known now: back above the keys.
func _panel_to_keys() -> void:
	if not screen.top_level:
		return
	var from := screen.global_transform
	_layout_screen()
	var place := screen.transform
	screen.top_level = true
	screen.global_transform = from
	if _dock_tween:
		_dock_tween.kill()
	_dock_tween = create_tween()
	_dock_tween.tween_method(func(w: float) -> void:
		if screen.top_level:     # not when it was put there in the meantime
			screen.global_transform = from.interpolate_with(keyboard.global_transform * place, w), 0.0, 1.0, 0.7).set_trans(Tween.TRANS_SINE)
	_dock_tween.tween_callback(_layout_screen)
	_log("[place] panel above the keys")


static func is_ahead(head: Transform3D, at: Vector3, tolerance: float) -> bool:
	var to := head.affine_inverse() * at
	var flat := ahead_of(head).basis.inverse() * (at - head.origin)
	return to.length() < 1.3 and absf(flat.y) < 0.35 and flat.z < 0.0 and rad_to_deg(absf(atan2(flat.x, -flat.z))) <= tolerance


func _place_keys() -> void:
	if (calibrating or fine_tune) and _keys_placed:   # before that they lie on the floor
		return
	if _has_calib and _away and ui_state == "menu" and within_reach(camera.global_position, _calib_base.origin, 0.9):
		_check_place = true
	if not _check_place:
		return
	_check_place = false
	_away = _has_calib and not within_reach(camera.global_position, _calib_base.origin, 1.6)
	if _has_calib and not _away:
		_apply_calibration()
	else:
		_place_in_front_of_head()
	_keys_placed = true
	if calibrating or fine_tune:
		_calib_before = keyboard.global_transform
	_log("[place] %s, head %s, calibrated %s" % ["in front of the head" if _away or not _has_calib else "calibrated", camera.global_position, _calib_base.origin])
	_refresh_options()


## Can someone with this head position play a keyboard at this position?
static func within_reach(head: Vector3, kb: Vector3, distance: float) -> bool:
	var d := head - kb
	return d.y > -0.1 and d.y < 1.4 and Vector2(d.x, d.z).length() < distance


func _place_in_front_of_head() -> void:
	keyboard.global_transform = ahead_of(camera.global_transform)


# ---------------------------------------------------------------- songs

## All MIDI files in a folder and its subfolders, by file name: [{path, category}].
## The subfolder is the category.
static func find_songs(dir: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	var folders := [""]
	folders.append_array(DirAccess.get_directories_at(dir))
	for sub: String in folders:
		for f in DirAccess.get_files_at(dir.path_join(sub)):
			if f.get_extension().to_lower() in GitHost.SONG_FILES:
				out.append({"path": dir.path_join(sub).path_join(f), "category": sub})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["path"].get_file() < b["path"].get_file())
	return out


func _scan_songs() -> void:
	songs.clear()
	song_meta.clear()
	var dirs: Array[String] = []
	dirs.append_array(SONG_DIRS)
	dirs.append(OS.get_executable_path().get_base_dir().path_join("songs"))
	dirs.append("user://songs")
	DirAccess.make_dir_recursive_absolute("user://songs")
	var files: Array[Dictionary] = []
	for d in dirs:
		files.append_array(find_songs(d))
	# Reading them all takes seconds on the headset, so every core reads some.
	song_meta.resize(files.size())
	if not files.is_empty():
		var read := func(i: int) -> void:
			var s := MidiSong.load_file(files[i]["path"])
			song_meta[i] = {"title": s.title, "dur": s.duration, "notes": s.notes.size(), "error": s.error, "hard": SongDifficulty.rate(s.notes),
				"genre": files[i]["category"] if files[i]["category"] != "" else OWN_SONGS, "composer": s.composer,
				"source": OWN_SONGS if not files[i]["path"].begins_with("res://") else (s.source if s.source != "" else "KeySight")}
		WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(read, files.size(), -1, true))
	for e in files:
		songs.append(e["path"])
	_own_count = songs.size()
	shelf.rate_missing()
	_add_loaded_songs()
	_log("[songs] %d found; your own .mid in %s" % [songs.size(), OS.get_executable_path().get_base_dir().path_join("songs")])
	_refresh_song_list()


## The songs from song sources come after the others. What is known about them is on the shelf.
func _add_loaded_songs() -> void:
	songs.resize(_own_count)
	song_meta.resize(_own_count)
	for k: String in shelf.entries:
		var e: Dictionary = shelf.entries[k]
		songs.append(SongShelf.DIR.path_join(e["file"].get_file()))
		song_meta.append({"title": e["title"], "dur": e["dur"], "notes": e["notes"], "error": "", "genre": LOADED_SONGS,
			"composer": e["composer"], "source": e["source"], "hard": int(e.get("hard", 0))})


func _on_loaded_songs_changed() -> void:
	var was := songs[song_index] if song_index < songs.size() else ""
	_add_loaded_songs()
	_refresh_song_list()
	_select_song(maxi(0, songs.find(was)))


func _play_loaded(key: String) -> void:
	_set_state("menu")
	ui.songs.pad.set_text("")
	_select_song(maxi(0, songs.find(SongShelf.DIR.path_join(shelf.entries[key]["file"].get_file()))))
	_start_preview()


func _refresh_song_list() -> void:
	var scores := ConfigFile.new()
	scores.load(SCORES_FILE)
	var list := []
	for i in songs.size():
		var m: Dictionary = song_meta[i]
		var best: float = scores.get_value("best", _score_key(i), -1.0)
		list.append({"title": m["title"], "dur": PracticeSession._mmss(m["dur"]),
			"best": ("%d%%" % roundi(best)) if best >= 0 else "",
			"genre": m["genre"], "composer": m["composer"], "source": m["source"], "hard": m["hard"]})
	ui.songs.set_songs(list)


## The next or previous song of what the list shows: a group, what was found, or all.
func _step_song(step: int) -> void:
	_select_song(ui.songs.neighbour(step))
	_start_preview()


## Arcade and classic are only presets: they set these options, and each option
## can still be changed on its own.
const GAMES := {
	"arcade": {"view": 0, "look": {"glow": true, "beams": true, "sparks": true},
		"mods": true, "parts": {"streak": true, "points": true, "bonus": true}},
	"classic": {"view": 2, "look": {"glow": true, "beams": true, "sparks": false},
		"mods": false, "parts": {"streak": true, "points": false, "bonus": false}},
}
var allow_mods := true
var show_parts := {"streak": true, "points": false, "bonus": false}
var level := SongVariant.FULL
var length := SongVariant.NORMAL


func _mod(m: String) -> bool:
	return allow_mods and mods.get(m, false)


func _set_game(id: String) -> void:
	var g: Dictionary = GAMES[id]
	view_mode = g["view"]
	for k: String in g["look"]:
		_set_look(k, g["look"][k])
	allow_mods = g["mods"]
	show_parts = g["parts"].duplicate()
	highway.fading = _mod("fading")


## The preset the options match right now, or "".
func _game() -> String:
	for id: String in GAMES:
		var g: Dictionary = GAMES[id]
		if view_mode == g["view"] and allow_mods == g["mods"] and show_parts == g["parts"] \
				and g["look"].keys().all(func(k: String) -> bool: return highway.get(k) == g["look"][k]):
			return id
	return ""


## Every level and length has its own best score.
func _score_key(i: int) -> String:
	var key := songs[i].get_file()
	return key if level == SongVariant.FULL and length == SongVariant.NORMAL else "%s#%d%d" % [key, level, length]


func _set_look(key: String, value: Variant) -> void:
	if key == "palette":
		NoteHighway.palette = clampi(value, 0, NoteHighway.PALETTES.size() - 1)
	else:
		highway.set(key, value)


## Let the chosen song fall for a moment, so you can see what you chose.
func _show_look() -> void:
	ui.refresh_look()
	if ui_state == "menu" and _preview_t == INF:
		_start_preview()


func _start_preview(silent := not preview_on) -> void:
	_stop_preview()
	_preview_silent = silent
	if (preview_on or silent) and ui_state == "menu" and not session.notes.is_empty():
		_preview_t = -0.35   # not for every song you only scroll past
		_preview_i = 0


func _stop_preview() -> void:
	_preview_t = INF
	for a in _preview_notes:
		piano.note_off(a[0])
	_preview_notes.clear()


func _update_preview(delta: float) -> void:
	if _preview_t == INF:
		return
	_preview_t += delta * session.speed   # at the practice speed
	var length := PREVIEW_SECONDS * session.speed
	for i in range(_preview_notes.size() - 1, -1, -1):
		if _preview_notes[i][1] <= _preview_t:
			piano.note_off(_preview_notes[i][0])
			_preview_notes.remove_at(i)
	var first: float = session.notes[0]["start"]
	while _preview_i < session.notes.size() and session.notes[_preview_i]["start"] - first <= _preview_t:
		var n: Dictionary = session.notes[_preview_i]
		_preview_i += 1
		var fade := clampf((length - _preview_t) / 3.0, 0.1, 1.0)   # softer towards the end
		if not _preview_silent:
			piano.play(n["pitch"], maxi(1, roundi(n["vel"] * 0.8 * fade)))
		highway.burst(n["pitch"], n["hand"], n["vel"])
		_preview_notes.append([n["pitch"], n["end"] - first])
	if _preview_t >= length or (_preview_i >= session.notes.size() and _preview_notes.is_empty()):
		_stop_preview()


func _select_song(i: int) -> void:
	if songs.is_empty():
		ui.set_selected(-1, "No songs found", "Put .mid files in ~/.local/share/KeySight/songs")
		return
	song_index = posmod(i, songs.size())
	var s := MidiSong.load_file(songs[song_index])
	s.title = song_meta[song_index]["title"]
	if s.error != "":
		_log("[song] %s: %s" % [songs[song_index].get_file(), s.error])
	SongVariant.apply(s, level, length, session.practice_hand)
	session.load_song(s)
	highway.set_notes(session.notes)
	_fingers_done = false
	score_model = ScoreModel.new()
	score_model.build(s, session.notes)
	ui.score.set_song(score_model, session.notes)
	keyboard.release_all()
	var left := 0
	for n in session.notes:
		if n["hand"] == 0:
			left += 1
	var info := tr("%s  ·  %d notes  ·  left %d / right %d") % [
		PracticeSession._mmss(s.duration), session.notes.size(), left, session.notes.size() - left]
	if s.pedal.size() > 0:
		info += tr("  ·  with pedal")
	var hard := SongDifficulty.rate(session.notes)     # of the level that is chosen
	if hard > 0:
		info = tr("Difficulty %d of 10: %s") % [hard, tr(SongDifficulty.name_of(hard)).to_lower()] + "\n" + info
	if s.error != "":
		info = tr("Can't read: %s") % tr(s.error)
	_song_info = info
	ui.set_selected(song_index, s.title, info)
	_refresh_options()
	_log("[song] %s: %d notes, %s, hands %s, pedal %d changes" % [
		s.title, session.notes.size(), PracticeSession._mmss(s.duration), s.hand_rule, s.pedal.size()])
	_save_settings()


# ---------------------------------------------------------------- states

func _set_state(st: String) -> void:
	_wifi_page = false
	_stop_app_notes()
	_stop_preview()
	ui_state = st
	_nav_quiet = 0.0
	_nav_settings = false
	_paused_by_keys = false
	ui.show_state(st)
	if st == "lesson":
		_layout_screen()
	highway.visible = st in ["lesson", "menu"] and view_mode != 1
	highway.clear()
	ui.set_score_enabled(view_mode != 0)


func _start_lesson() -> void:
	ui.clear_timing()
	if session.notes.is_empty():
		return
	session.restart()
	keyboard.release_all()
	_pause_keys_free = not session.notes.any(func(n: Dictionary) -> bool: return n["pitch"] in KeyNav.PAUSE_KEYS)
	_pause_keys_down.clear()
	_set_state("lesson")
	# In wait mode the clock starts on the first correct key.
	session.playing = not session.wait_mode
	_update_hud(true)


## Modifier "App plays the other hand": sounds the notes you are not practising.
func _play_other_hand() -> void:
	for i in range(_app_notes.size() - 1, -1, -1):
		if _app_notes[i][1] <= session.t:
			piano.note_off(_app_notes[i][0])
			_app_notes.remove_at(i)
	if not _mod("accompany") or not session.playing:
		return
	var i := session.cursor()
	while i < session.notes.size() and session.notes[i]["start"] <= session.t:
		var n: Dictionary = session.notes[i]
		i += 1
		if n["state"] != NoteHighway.OTHER_HAND or n.has("app_on"):
			continue
		n["app_on"] = true
		if n["start"] > session.t - 0.3:   # not the notes that were skipped
			piano.play(n["pitch"], n["vel"])
			_app_notes.append([n["pitch"], n["end"]])


func _stop_app_notes() -> void:
	for a in _app_notes:
		piano.note_off(a[0])
	_app_notes.clear()


func _to_menu() -> void:
	if ui_state == "lesson":
		_maybe_report_partial()
	session.playing = false
	keyboard.release_all()
	keyboard.clear_hints()
	_set_state("menu")


func _toggle_play() -> void:
	match ui_state:
		"menu":
			_start_lesson()
		"results":
			_start_lesson()
		"lesson":
			if session.done:
				_start_lesson()
			else:
				session.toggle_play()
				_paused_by_keys = false
	_update_hud(true)


func _maybe_report_partial() -> void:
	if session.done or session.hits + session.wrong + session.missed < 10:
		return
	var rep := session.build_report()
	_save_report(rep, true)


# ---------------------------------------------------------------- input

func _on_devices_changed(devices: PackedStringArray) -> void:
	if not devices.is_empty():
		_use_device(PianoDevices.profile(devices[0]))
	_refresh_diagnostics()
	_refresh_options()
	if follower and ui_state in ["menu", "calib"] and calibrator.samples.is_empty() and not fine_tune:   # plugged in later
		if not calibrating or (not devices.is_empty() and not PianoDevices.profile(devices[0]).get("confirmed", false)):
			_next_step()


# ---------------------------------------------------------------- steps after the start
# 1. which piano is it (once per piano), 2. where is it, then the menu.

var _demo_mult := 8               # for --state timing
var _placed := false             # the place is known since the start
var _device := {}                # being set up: {"stage", "low", "high", "sound_before"}


func _use_device(p: Dictionary) -> void:
	if p.is_empty():
		return
	if not _sound_chosen:
		piano.enabled = not p["own_sound"]
	if p["low"] != PianoKeyboard.lowest or p["high"] != PianoKeyboard.highest:
		keyboard.set_range(p["low"], p["high"])
		highway.keys_changed()
		KeyNav.update_pause_keys()
		key_nav.show_groups([])
		_select_song(song_index)   # leaves out notes this piano doesn't have
		if follower:
			follower.lost()


func _next_step() -> void:
	if not midi.devices.is_empty():
		var p := PianoDevices.profile(midi.devices[0])
		if not p.get("confirmed", false):
			_device_step("known" if not p.is_empty() else "low")
			return
	if xr_active and not _placed:
		_start_calibration()
	elif ui_state in ["step", "calib"]:
		_set_state("menu")


## What to do at the piano, or how the connection is.
func _show_wifi() -> void:
	_set_state("step")
	_wifi_page = true
	var ip := WifiPiano.address()
	var text := ""
	if ip == "":
		text = tr("This device is not in a network.")
	elif wifi.connected != "":
		text = tr("%s is connected.") % wifi.connected
	else:
		text = tr("Plug the piano into an Android phone in the same Wi-Fi. On the phone, open Chrome and type:\n%s:%d\nChrome warns about the page because it comes from KeySight itself: choose Advanced, then Continue.\nOr use a program for RTP-MIDI: address %s, port %d.") % [ip, WifiPiano.PAGE_PORT, ip, WifiPiano.RTP_PORT]
	ui.show_step("Piano over Wi-Fi", text, [["Done", "back"], ["Switch off", "wifi_off"]])


func _device_step(stage: String) -> void:
	calibrating = false
	if midi.devices.is_empty():
		_set_state("step")
		ui.show_step("Your piano", "No piano connected. Plug it in with a USB cable and switch it on.", [["Back", "back"]])
		return
	var p := PianoDevices.profile(midi.devices[0])
	if _device.has("sound_before"):
		piano.enabled = _device["sound_before"]
		_device.erase("sound_before")
	_device["stage"] = stage
	_set_state("step")
	match stage:
		"known":
			ui.show_step(p["title"], (tr("%d keys, has its own sound.") if p["own_sound"] else tr("%d keys, no sound of its own: KeySight plays the piano.")) % (p["high"] - p["low"] + 1),
				[["That's right", "device_ok"], ["Change", "device_edit"]])
		"low":
			ui.show_step("Your piano", tr("%s is connected.\nPress the lowest key, on the far left.") % PianoDevices.id_of(midi.devices[0]), [["It has 88 keys", "device_88"]])
		"high":
			ui.show_step("Your piano", "Now press the highest key, on the far right.", [["Start again", "device_edit"]])
		"sound":
			_device["sound_before"] = piano.enabled
			piano.enabled = false
			ui.show_step("Your piano", tr("%d keys. Now press a few keys:\ndo you hear the piano itself?") % (_device["high"] - _device["low"] + 1),
				[["Yes, I hear it", "device_sound", true], ["No, KeySight should play", "device_sound", false], ["Start again", "device_edit"]])


func _device_note(note: int) -> void:
	keyboard.set_key(note, true)
	match _device.get("stage", ""):
		"low":
			_device["low"] = note
			_device_step("high")
		"high":
			if PianoDevices.plausible(_device["low"], note):
				_device["high"] = note
				_device_step("sound")
			else:
				ui.show_step("Your piano", "That doesn't fit. Press the lowest key again, on the far left.", [["It has 88 keys", "device_88"]])
				_device["stage"] = "low"


func _device_done(p: Dictionary) -> void:
	PianoDevices.save(midi.devices[0], p)
	_log("[piano] %s: keys %d to %d, own sound %s" % [PianoDevices.id_of(midi.devices[0]), p["low"], p["high"], p["own_sound"]])
	_sound_chosen = false   # what was just said counts
	_use_device(p)
	_sound_chosen = true
	_device = {}
	_save_settings()
	_refresh_options()
	_next_step()


## The headset was put on (again) or recentred: the system may have begun a new room.
func _on_put_on() -> void:
	_check_place = true
	if _front < 0.0 and ui_state != "lesson":
		_front = 35.0
	if follower == null or follower.state == PianoFollower.OFF:
		return
	follower.lost()
	get_tree().create_timer(4.0).timeout.connect(func() -> void:
		if not follower.sure and ui_state == "menu":
			_start_calibration())


var key_nav: KeyNav
var finger_numbers: FingerNumbers
var finger_mode := FingerNumbers.OFF
var _fingers_done := false      # fingers are worked out for this song
var _mouse_note := -1
var _pause_keys_free := false     # the song doesn't use the two lowest white keys
var _pause_keys_down := {}
var _paused_by_keys := false


func _on_note_on(note: int, vel: int, _ch: int) -> void:
	_nav_quiet = 0.0
	if ui_state == "step":
		if not key_nav.note_on(note):
			_device_note(note)
		return
	if calibrating:
		keyboard.set_key(note, true, vel)
		_calibration_sample(note)
		return
	if key_nav.note_on(note):
		keyboard.flash(note, COLOR_OK)
		return
	if ui_state == "lesson" and _pause_keys_free and note in KeyNav.PAUSE_KEYS:
		# Both together pause; on their own they are not in this song.
		_pause_keys_down[note] = true
		if _pause_keys_down.size() == 2 and not session.done:
			session.playing = false
			_paused_by_keys = true
			_update_hud(true)
		return
	if ui_state == "lesson" and _paused_by_keys:
		keyboard.set_key(note, true, vel)
		return
	if ui_state == "menu":
		_stop_preview()
		keyboard.set_key(note, true, vel)
		return
	if ui_state != "lesson":
		keyboard.set_key(note, true, vel)
		return
	var r := session.note_on(note, vel)
	match r["kind"]:
		"hit":
			keyboard.set_key(note, true, vel, COLOR_OK)
			ui.show_timing(r["dt_ms"])
			highway.burst(note, session.notes[session._active_hits[note]]["hand"], vel, 1.0 + 0.2 * session.mult if show_parts["bonus"] else 1.0)
			if show_parts["streak"] and highway.sparks and session.streak in [25, 50, 100, 200, 500]:
				highway.celebrate()
			_update_hud()
		"wrong":
			keyboard.set_key(note, true, vel, COLOR_BAD)
			_update_hud()
		_:
			keyboard.set_key(note, true, vel)


func _update_fingers() -> void:
	var preview := ui_state == "menu" and _preview_t != INF
	finger_numbers.visible = finger_mode != FingerNumbers.OFF and not session.notes.is_empty() and (preview or ui_state == "lesson")
	if not finger_numbers.visible:
		return
	# Keys that give no hints don't show numbers either.
	var keys := finger_mode == FingerNumbers.KEYS and not _mod("no_hints")
	if finger_numbers.on_keys != keys:
		finger_numbers.on_keys = keys
	if not _fingers_done:
		_fingers_done = true
		finger_numbers.set_notes(session.notes)
	if preview:
		finger_numbers.update(session.notes[0]["start"] + _preview_t, 0)
	else:
		finger_numbers.update(session.t, session.cursor())


const MOD_IDS := ["accompany", "no_hints", "strict", "loop"]
const MOD_SHORT := ["Other hand", "No hints", "Strict", "Loop"]
var _nav_settings := false      # the piano keys show the settings
var _nav_quiet := 0.0           # s since a key was played: the last notes of a song must not press anything


## What the piano keys do right now, see KeyNav.show_groups().
func _nav_groups() -> Array:
	if calibrating or fine_tune:
		return []
	if ui_state == "lesson" and not _paused_by_keys:
		if not _pause_keys_free or session.done:
			return []
		return [["PAUSE", "press both", false, [[KeyNav.PAUSE_KEYS[0], "", "", true], [KeyNav.PAUSE_KEYS[1], "", "", true]]]]
	if ui_state == "results" and _nav_quiet < 1.5 and not key_nav.keys.values().has("restart"):
		return []
	if ui_state == "sources" or ui_state == "menu" and ui.songs.pad.typing:
		return [["MOVE", "", false, [[-5, "<", "focus_back"], [-4, ">", "focus_next"]]], ["PRESS", "", true, [[0, "", "focus_press"]]],
			["BACK", "", false, [[4, "", "page_back"]]]]
	if ui_state == "menu" and _nav_settings:
		return _nav_setting_groups()
	# Left of the middle C: what you play. Right of it: how. The same thing is always on the same key.
	var speed := ["SPEED", "%d%%" % roundi(session.speed * 100.0), false, [[-12, "-", "slower"], [-11, "+", "faster"]]]
	var hand := ["HAND", {-1: "Both", 0: "Left", 1: "Right"}[session.practice_hand], false, [[-8, "", "hand"]]]
	var level_key := ["LEVEL", ["Easy", "Medium", "Full"][level], false, [[-14, "", "next_level"]]]
	var length_key := ["LENGTH", ["Short", "Normal", "Long"][length], false, [[-17, "", "next_length"]]]
	var mode := ["MODE", "Wait" if session.wait_mode else "Play along", false, [[3, "", "mode"]]]
	var game := ["STYLE", {"arcade": "Arcade", "classic": "Classic", "": "Custom"}[_game()], false, [[6, "", "game_switch"]]]
	var mods_right := []
	for m in MOD_IDS.size():   # each modifier has its own key, lit when it is on
		var on := _mod(MOD_IDS[m])
		var value := "on" if on else "off"
		if m == 0 and session.practice_hand < 0:
			on = false
			value = "one hand only"
		mods_right.append([MOD_SHORT[m], value, "on" if on else false, [[9 + m * 3, "", "mod_" + MOD_IDS[m]]]])
	match ui_state:
		"step":
			if _wifi_page:
				return [["BACK", "", true, [[0, "", "leave"]]]]
			return [["THAT'S RIGHT", "", true, [[0, "", "device_ok"]]]] if _device.get("stage", "") == "known" else []
		"menu":
			return [["SORTED BY", SongList.GROUPINGS.filter(func(g: Array) -> bool: return g[0] == ui.songs.by)[0][1], false, [[-23, "", "group_by"]]],
				["CATEGORY", ui.songs.group if ui.songs.group != "" else "All", false, [[-20, "", "next_category"]]], length_key, level_key, speed, hand,
				["SONG", "", false, [[-5, "<", "song_back"], [-4, ">", "song_next"]]], ["START", "", true, [[0, "", "restart"]]],
				mode, game] + mods_right + [["SETTINGS", "", false, [[25, ">", "settings"]]]]
		"results":
			return [length_key, level_key, speed, hand, ["MENU", "", false, [[-4, "", "menu"]]], ["AGAIN", "", true, [[0, "", "restart"]]],
				["NEXT SONG", "", false, [[4, "", "next_song"]]]] + mods_right
		"lesson":
			return [speed, ["MENU", "", false, [[-4, "", "menu"]]], ["CONTINUE", "", true, [[0, "", "resume"]]],
				["RESTART", "", false, [[4, "", "restart"]]]]
		"diag":
			return [["BACK", "", true, [[0, "", "leave"]]]]
	return []


func _nav_setting_groups() -> Array:
	var switch := func(caption: String, on: bool, at: int, what: String) -> Array:
		return [caption, "on" if on else "off", "on" if on else false, [[at, "", what]]]
	var out := [["LANGUAGE", "English", false, [[-20, "", "lang"]]],
		["KEYS", KEY_ALPHA_NAMES[key_alpha_i], false, [[-16, "", "keys"]]],
		["VOLUME", "%d%%" % roundi(piano.volume * 100.0), false, [[-12, "-", "vol_down"], [-11, "+", "vol_up"]]],
		switch.call("SOUND", piano.enabled and piano.available(), -7, "sound"),
		["SEARCH", "", false, [[-3, "", "search"]]],
		["BACK", "", true, [[0, "", "settings_back"]]],
		switch.call("PREVIEW", preview_on, 5, "preview"),
		["FINGERS", FingerNumbers.NAMES[finger_mode], "on" if finger_mode > 0 else false, [[9, "", "next_fingers"]]]]
	out.append(["MORE SONGS", "", false, [[25, "", "sources"]]])
	if xr_active:
		out.append(switch.call("ROOM", passthrough_on, 13, "pass"))
		if _can_follow():
			out.append(switch.call("CAMERAS", follow_on, 17, "follow"))
		out.append(["FIND PIANO", "", false, [[21, "", "calib"]]])
	return out


## The key for the next group also goes to its first song.
func _next_group() -> void:
	ui.songs.next_group()
	if ui.songs.group != "" and ui.songs.group_of(ui.songs.songs[song_index]) != ui.songs.group:
		_step_song(1)


func _on_key_nav(what: String) -> void:
	match what:
		"settings", "settings_back":
			_nav_settings = what == "settings"
			ui._show_tab("options" if _nav_settings else "mods")
		"next_category": _next_group()
		"focus_back", "focus_next": ui.focus_step(1 if what == "focus_next" else -1)
		"focus_press": ui.focus_press()
		"search":
			_nav_settings = false
			ui.songs.pad.set_typing(true)
		"page_back":
			if ui_state == "menu":
				ui.songs.pad.set_typing(false)
			elif ui.sources.pad.typing:
				ui.sources.pad.set_typing(false)
			else:
				ui.sources.go_back()
		"group_by":
			var ways := SongList.GROUPINGS.map(func(g: Array) -> String: return g[0])
			ui.songs.set_grouping(ways[(ways.find(ui.songs.by) + 1) % ways.size()])
		"next_fingers": _on_ui("fingers", (finger_mode + 1) % 3)
		"next_level": _on_ui("level", (level + 1) % 3)
		"next_length": _on_ui("length", (length + 1) % 3)
		"vol_up": _on_ui("volume", 0.1)
		"vol_down": _on_ui("volume", -0.1)
		"song_back", "song_next": _step_song(1 if what == "song_next" else -1)
		"hand": _on_ui("hand", [-1, 1, 0][([-1, 1, 0].find(session.practice_hand) + 1) % 3])
		"mode": _on_ui("mode", not session.wait_mode)
		"game_switch": _on_ui("game", "classic" if _game() == "arcade" else "arcade")
		"resume": _toggle_play()
		"next_song": _on_ui("next", null)
		"leave": _on_ui("back", null)
		_:
			if not what.begins_with("mod_"):
				_on_ui(what, null)
				return
			if not allow_mods:   # classic: whoever asks for a modifier gets it, and only that one
				allow_mods = true
				for m: String in MOD_IDS:
					mods[m] = false
			_on_ui("mod", what.trim_prefix("mod_"))


func _on_note_off(note: int, _ch: int) -> void:
	key_nav.note_off(note)
	_pause_keys_down.erase(note)
	keyboard.set_key(note, false)
	session.note_off(note)


func _on_cc(cc: int, value: int, _ch: int) -> void:
	if cc == 64:
		session.pedal(value)
	elif cc == 66:
		var down := value >= 64
		if down and not _sostenuto_down and not calibrating:
			_toggle_play()
		_sostenuto_down = down


func _on_button(button: StringName, hand: StringName) -> void:
	var b := String(button)
	if b == "trigger_click":
		var now := Time.get_ticks_msec()
		if now - int(_trigger_msec.get(hand, 0)) < 400:
			return   # ignore double trigger events
		_trigger_msec[hand] = now
		var c: XRController3D = hands[hand]
		var hit := screen.ray_hit(c.global_position, -c.global_basis.z)
		if not hit.is_empty() and screen.is_over_ui(hit["px"]):
			_pointer_hand = hand
			screen.click(hit["px"])
		elif calibrating and not _cameras_on():
			_finish_calibration()
	elif b == "ax_button":
		_toggle_play()
	elif b == "by_button":
		if ui_state == "lesson" or ui_state == "results":
			_start_lesson()


func _unhandled_input(event: InputEvent) -> void:
	if not xr_active:
		var mm := event as InputEventMouseMotion
		if mm:
			var hit := screen.ray_hit(camera.project_ray_origin(mm.position), camera.project_ray_normal(mm.position))
			if hit.is_empty():
				screen.pointer_leave()
			else:
				screen.pointer_move(hit["px"])
			return
		var mb := event as InputEventMouseButton
		if mb:
			var hit := screen.ray_hit(camera.project_ray_origin(mb.position), camera.project_ray_normal(mb.position))
			if not hit.is_empty() and _mouse_note < 0:
				screen.pointer_button(hit["px"], mb.pressed, mb.button_index)
			elif mb.button_index == MOUSE_BUTTON_LEFT:
				# Without a piano: press the keys with the mouse.
				if _mouse_note >= 0:
					_demo_send(_mouse_note, 0, false)
				_mouse_note = keyboard.note_at(camera.project_ray_origin(mb.position), camera.project_ray_normal(mb.position)) if mb.pressed else -1
				if _mouse_note >= 0:
					_demo_send(_mouse_note, 80, true)
			return
	var k := event as InputEventKey
	if k == null or not k.pressed or (k.echo and not k.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]):
		return
	var pad := ui.pad()
	if pad != null and pad.typing:
		pad.key(k)
		return
	if pad != null and k.keycode == KEY_F and k.ctrl_pressed:
		pad.set_typing(true)
		return
	if fine_tune and k.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		return   # the arrow keys are used for adjusting then
	if ui_state != "lesson":
		match k.keycode:
			KEY_LEFT: ui.focus_towards(Vector2.LEFT)
			KEY_RIGHT: ui.focus_towards(Vector2.RIGHT)
			KEY_UP: ui.focus_towards(Vector2.UP)
			KEY_DOWN: ui.focus_towards(Vector2.DOWN)
			KEY_ENTER, KEY_KP_ENTER: ui.focus_press()
		if k.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_ENTER, KEY_KP_ENTER]:
			return
	match k.keycode:
		KEY_PAGEUP: _on_ui("step", -1)
		KEY_PAGEDOWN: _on_ui("step", 1)
		KEY_SPACE: _toggle_play()
		KEY_LEFT: _on_ui("step", -1)
		KEY_RIGHT: _on_ui("step", 1)
		KEY_UP: _on_ui("faster", null)
		KEY_DOWN: _on_ui("slower", null)
		KEY_W: _on_ui("mode", not session.wait_mode)
		KEY_H: _on_ui("hand", [-1, 1, 0][([-1, 1, 0].find(session.practice_hand) + 1) % 3])
		KEY_R: _on_ui("restart", null)
		KEY_B: session.seek(-5.0)
		KEY_K: _on_ui("calib", null)
		KEY_P: _on_ui("pass", null)
		KEY_ESCAPE: _on_ui("menu", null)


func _on_ui(id: String, arg: Variant) -> void:
	match id:
		"song":
			_select_song(int(arg))
			_start_preview()
		"step": _step_song(int(arg))
		"look":
			for k: String in arg:
				_set_look(k, arg[k])
			_show_look()
		"look_toggle":
			_set_look(arg, not highway.get(arg))
			_show_look()
		"look_random":
			_set_look("palette", randi_range(0, NoteHighway.PALETTES.size() - 1))
			_set_look("style", randi_range(0, 3))
			for k in ["glow", "beams", "sparks"]:
				_set_look(k, randf() < 0.7)
			_show_look()
		"preview":
			preview_on = not preview_on
			_stop_preview()
		"start": _start_lesson()
		"mode": session.set_wait_mode(bool(arg))
		"hand":
			session.set_practice_hand(int(arg))
			if level == SongVariant.EASY:   # one hand only: which one may have changed
				_select_song(song_index)
		"game":
			_set_game(arg)
			_layout_screen()
			_set_state(ui_state)
			_show_look()
		"part": show_parts[arg] = not show_parts[arg]
		"fingers":
			finger_mode = arg
			_show_look()
		"allow_mods":
			allow_mods = not allow_mods
			highway.fading = _mod("fading")
		"level", "length":
			set(id, int(arg))
			_refresh_song_list()
			_select_song(song_index)
			_start_preview()
		"lang": _set_language(Languages.next(TranslationServer.get_locale()))
		"view":
			view_mode = int(arg)
			_layout_screen()
			_set_state(ui_state)
			_show_look()
		"screen_up":
			screen_dy = clampf(screen_dy + 0.03, -0.30, 0.30)
			_layout_screen()
		"screen_down":
			screen_dy = clampf(screen_dy - 0.03, -0.30, 0.30)
			_layout_screen()
		"tilt_more":
			screen_tilt = clampf(screen_tilt + 4.0, -20.0, 30.0)
			_layout_screen()
		"tilt_less":
			screen_tilt = clampf(screen_tilt - 4.0, -20.0, 30.0)
			_layout_screen()
		"slower", "faster", "tempo_reset":
			session.speed = 1.0 if id == "tempo_reset" else PracticeSession.next_speed(session.speed, id == "faster")
			if preview_on and _preview_t == INF:
				_start_preview()   # hear the new speed
		"keys":
			key_alpha_i = (key_alpha_i + 1) % KEY_ALPHAS.size()
			keyboard.base_alpha = KEY_ALPHAS[key_alpha_i]
		"pass": _set_passthrough(not passthrough_on)
		"follow": _toggle_follow()
		"wifi":
			wifi.start()
			_show_wifi()
		"wifi_off":
			wifi.stop()
			_set_state("menu")
		"camera_picture": _show_camera_picture()
		"setup_cancel":
			follow_on = false
			follower.stop()
			_set_state("menu")
		"sound":
			piano.enabled = not piano.enabled
			_sound_chosen = true
		"volume": piano.volume += float(arg)
		"mod":
			mods[arg] = not mods.get(arg, false)
			highway.fading = _mod("fading")
			_stop_app_notes()
		"hz": _next_refresh_rate()
		"diag":
			_refresh_diagnostics()
			_set_state("diag")
			ui.set_camera_picture(null)
		"back": _set_state("menu")
		"sources":
			_set_state("sources")
			ui.sources.start()
		"calib": _start_calibration()
		"device_edit": _device_step("low")
		"device_ok": _device_done(PianoDevices.profile(midi.devices[0]))
		"device_88":
			_device["low"] = 21
			_device["high"] = 108
			_device_step("sound")
		"device_sound":
			_device_done({"title": PianoDevices.profile(midi.devices[0]).get("title", PianoDevices.id_of(midi.devices[0])),
				"low": _device["low"], "high": _device["high"], "own_sound": arg})
		"calib_done":
			if fine_tune:
				_finish_tune()
			else:
				_finish_calibration()
		"calib_cancel": _cancel_calibration()
		"tune": _start_tune()
		"pause": _toggle_play()
		"restart": _start_lesson()
		"menu": _to_menu()
		"next":
			_set_state("menu")
			_step_song(1)
	_save_settings()
	_refresh_options()


func _look() -> Dictionary:
	return {"palette": NoteHighway.palette, "style": highway.style, "glow": highway.glow, "beams": highway.beams, "sparks": highway.sparks}


func _refresh_options() -> void:
	ui.set_options({"wait": session.wait_mode, "hand": session.practice_hand, "speed": session.speed,
		"keys": KEY_ALPHA_NAMES[key_alpha_i], "passthrough": passthrough_on, "view": view_mode,
		"wifi": wifi.on, "follow": follow_on, "follow_available": _can_follow(), "follow_text": _follow_text(),
		"calib": xr_active and (_away or not _has_calib),
		"sound": piano.enabled and piano.available(), "sound_disabled": not piano.available(),
		"bpm": session.song.bpm() if session.song else 120.0,
		"look": _look(),
		"game": _game(), "fingers": finger_mode, "allow_mods": allow_mods, "parts": show_parts, "level": level, "length": length,
		"preview": preview_on, "mods": mods, "volume": piano.volume,
		"hz_text": _hz_text(),
		"hz_disabled": not xr_active,
		"hz_note": tr("Choose 72, 90 or 120 Hz. If the headset doesn't offer it right away, it applies after restarting KeySight.")})


# ---------------------------------------------------------------- refresh rate

var _wanted_rate := 0.0
var view_mode := 2          # 0 falling notes, 1 score, 2 both
var screen_dy := 0.0       # set by the user: panel higher/lower (m)
var screen_tilt := 0.0     # set by the user: extra tilt (degrees)


## Places the panel, the same in every view so that it doesn't jump: low like a
## music stand, right above the falling notes, leaning back (top away from you).
func _layout_screen() -> void:
	screen.top_level = false
	highway.max_height = NoteHighway.SHORT_HEIGHT
	var bottom := NoteHighway.SHORT_HEIGHT + 0.03
	var tilt := -8.0 + screen_tilt
	# Centre of the panel, taking the tilt into account.
	var half := SCREEN_H / 2.0
	var y := bottom + half * cos(deg_to_rad(tilt)) + screen_dy
	var z := -0.20 + half * sin(deg_to_rad(tilt))
	screen.position = Vector3(0, y, z)
	screen.rotation_degrees = Vector3(tilt, 0, 0)
var score_model: ScoreModel


func _refresh_rates() -> Array:
	if not xr_active or not xr.has_method("get_available_display_refresh_rates"):
		return []
	var r: Array = xr.get_available_display_refresh_rates()
	r.sort()
	return r


func _current_rate() -> float:
	if not xr_active or not ("display_refresh_rate" in xr):
		return 0.0
	return float(xr.display_refresh_rate)


func _apply_refresh_rate(rate: float) -> void:
	if rate <= 0.0 or not (rate in _refresh_rates()):
		return
	xr.display_refresh_rate = rate
	Engine.physics_ticks_per_second = roundi(rate)
	_log("[hz] requested %.0f Hz, now %.0f Hz (available: %s)" % [rate, _current_rate(), _refresh_rates()])


const HZ_CHOICES := [72.0, 90.0, 120.0]
const HZ_FILE := "keysight_hz.txt"   # next to the app; the launcher script applies it in SteamVR


func _hz_text() -> String:
	var now := _current_rate()
	if _wanted_rate > 0.0 and absf(_wanted_rate - now) > 0.5:
		return tr("%d Hz (restart)") % roundi(_wanted_rate)
	return "%d Hz" % roundi(now) if now > 0.0 else "Hz"


## Cycles 72 -> 90 -> 120 Hz. If OpenXR offers the rate right away we
## switch directly. Otherwise we write the choice to a file; the launcher
## script sets it as SteamVR preference for this app, so it applies after a restart.
func _next_refresh_rate() -> void:
	var base := _wanted_rate if _wanted_rate > 0.0 else _current_rate()
	var i := -1
	for k in HZ_CHOICES.size():
		if absf(HZ_CHOICES[k] - base) < 0.5:
			i = k
	_wanted_rate = HZ_CHOICES[(i + 1) % HZ_CHOICES.size()]
	var rates := _refresh_rates()
	for r in rates:
		if absf(r - _wanted_rate) < 0.5:
			_apply_refresh_rate(r)
	var f := FileAccess.open(OS.get_executable_path().get_base_dir().path_join(HZ_FILE), FileAccess.WRITE)
	if f:
		f.store_string(str(roundi(_wanted_rate)))
		f.close()
	_log("[hz] chose %d Hz (now %.0f, OpenXR offers %s)" % [roundi(_wanted_rate), _current_rate(), rates])


# ---------------------------------------------------------------- calibration

const CALIB_STEPS := "Hold a controller and press real keys with the yellow dot, one at a time, close to the front edge.\nStart at the far left, then the far right, then a few in the middle. Then press Done."


# ---------------------------------------------------------------- follow the piano

var follower: PianoFollower
var follow_on := false
var _calib_saved := 0


func _setup_follower() -> void:
	follower = PianoFollower.new()
	follower.log_line = _log
	follower.head = func() -> Transform3D: return camera.global_transform
	follower.keys = func() -> Transform3D:
		var busy := fine_tune or calibrating and not calibrator.samples.is_empty()
		return Transform3D(Basis.IDENTITY, Vector3.INF) if busy else _calib_base
	follower.moved.connect(_on_piano_moved)
	follower.found.connect(_on_piano_found)
	follower.state_changed.connect(_on_follower_state)
	ui.password_entered.connect(_on_password)
	ui.sources.shelf = shelf
	ui.sources.songs_changed.connect(_on_loaded_songs_changed)
	ui.sources.play.connect(_play_loaded)
	ui.songs.grouped.connect(func(_by: String, _group: String) -> void: _save_settings())
	add_child(follower)
	if follow_on and _can_follow():
		follower.start()
	_refresh_options()


var notice: PlaceNotice


## What is wrong with the place of the keys, "" for nothing. The page of the calibration and the
## steps after the start say it themselves.
func _place_problem() -> String:
	if not _cameras_on() or calibrating or fine_tune or ui_state in ["calib", "setup", "step"]:
		return ""
	if follower.far_off():
		return "The keys are not on your piano"
	var since := Time.get_ticks_msec() - follower.lost_at
	if not follower.sure and since > 1500 and since < 20000:   # not forever when it can't be seen
		return "Where is your piano?"
	return ""


func _update_notice(delta: float) -> void:
	if follower == null:
		return
	var what := _place_problem()
	if what != "" or notice.visible:
		notice.update(what, follower.progress(), follower.sure and not calibrating, delta)


func _can_follow() -> bool:
	return xr_active and HeadsetCameras.available()


func _toggle_follow() -> void:
	follow_on = not follow_on
	if follow_on:
		follower.start()
	else:
		follower.stop()


func _on_follower_state() -> void:
	if follower.state == PianoFollower.NEEDS_PERMISSION:
		if ui_state in ["menu", "calib"]:
			calibrating = false
			_set_state("setup")
			ui.show_setup("")
		else:
			follow_on = false
	if calibrating and calibrator.samples.is_empty():
		_show_calib()
	_refresh_options()


func _on_password(password: String) -> void:
	ui.show_setup("One moment ...", true)
	follower.install(password, func(problem: String) -> void:
		if ui_state != "setup":
			return
		if problem != "":
			ui.show_setup(problem)
			return
		follow_on = true
		follower.start()
		_start_calibration())


## Shows the newest camera picture and keeps this one (only on this headset), to look
## for errors later.
func _show_camera_picture() -> void:
	var img := follower.picture()
	ui.set_camera_picture(img)
	if img == null:
		ui.set_diag(tr("No camera picture yet. Switch on \"Follow the piano\" and look at the keys."))
	else:
		img.save_png("user://camera/view.png")


func _follow_text() -> String:
	if not follow_on or follower == null:
		return tr("Follow the piano")
	match follower.state:
		PianoFollower.RUNNING:
			if follower.last_shift > 0.0:
				return tr("Follow the piano: moved %d mm") % ceili(follower.last_shift * 1000.0)
			return tr("Follow the piano: active")
		PianoFollower.FAILED: return tr("Follow the piano: no pictures")
	return tr("Follow the piano: looking")


## The cameras saw where the piano is: glide there. What was set with "Adjust" stays on top.
func _on_piano_moved(to: Transform3D) -> void:
	var far := to.origin.distance_to(_calib_base.origin) > 0.005
	_calib_base = to
	if far or Time.get_ticks_msec() - _calib_saved > 20000:   # not every second
		_calib_saved = Time.get_ticks_msec()
		_save_calibration()
		_refresh_options()
	var from := keyboard.global_transform
	create_tween().tween_method(func(w: float) -> void:
		if not calibrating and not fine_tune and not _away:
			keyboard.global_transform = from.interpolate_with(to * _fine(), w), 0.0, 1.0, 0.6)


## Seen for the first time: this is the place, wherever it was before.
func _on_piano_found(at: Transform3D) -> void:
	var before := _calib_base
	_has_calib = true
	_away = false
	_placed = true
	_on_piano_moved(at)
	if calibrating:
		calibrating = false
		keyboard.base_alpha = KEY_ALPHAS[key_alpha_i]
		_next_step()
	_panel_to_keys()
	_log("[place] seen at %s, was %s" % [at.origin, before.origin])


func _cameras_on() -> bool:
	return follower != null and follower.state in [PianoFollower.STARTING, PianoFollower.WAITING, PianoFollower.RUNNING]


func _show_calib() -> void:
	if _cameras_on():
		ui.set_calib("Where is your piano?", "Look at the keys, so that you see all of them, and keep your head still for a moment.\nTake your hands off the keys.",
			"Looking for the piano ...", -1, true, true, false, "Use the controller", false)
	else:
		ui.set_calib("Calibrate", CALIB_STEPS, calibrator.status_text(), 0, false, true, false, "Use the cameras" if _can_follow() else "")


func _start_calibration() -> void:
	if follower:
		follower.lost()
	calibrating = true
	fine_tune = false
	session.playing = false
	_calib_before = keyboard.global_transform
	calibrator.reset()
	keyboard.base_alpha = 1.0
	_set_state("calib")
	_show_calib()
	_log("[calibration] started")


func _calibration_sample(note: int) -> void:
	if _cameras_on():
		return   # they do it
	var p := _pressing_point(note)
	if p == Vector3.ZERO:
		_log("[calibration] %s ignored: no controller tracked" % MidiMonitor.note_name(note))
		ui.set_calib("Calibrate", CALIB_STEPS, tr("No controller seen. Hold a controller (light on) and press again."),
			calibrator.samples.size(), calibrator.last_fit.get("ok", false))
		return
	var msg := calibrator.add_sample(note, p)
	if msg == "":
		return
	_log("[calibration] %s @ %s: %s" % [MidiMonitor.note_name(note), p, msg])
	var f := calibrator.last_fit
	ui.set_calib("Calibrate", CALIB_STEPS, msg, calibrator.samples.size(), f.get("ok", false))
	if f.get("ok", false):
		# Live preview: the keyboard jumps to the new place right away.
		keyboard.place_by_corners(f["left"], f["right"], Vector3.UP, true)


## Which controller pressed the key? With a fit: the controller closest
## to the predicted place. Otherwise: the controller that just moved
## down fastest.
func _pressing_point(note: int) -> Vector3:
	var f := calibrator.last_fit
	# Only controllers that are really tracked (otherwise the position is 0,0,0).
	var tracked: Array = []
	for h in hands.keys():
		if _hand_live.get(h, false):
			tracked.append(h)
	if tracked.is_empty():
		return Vector3.ZERO
	var best: StringName = tracked[0]
	if f.get("ok", false):
		var pred := calibrator.predict(note)
		var d_best := INF
		for h in tracked:
			var d: float = hands[h].global_position.distance_to(pred)
			if d < d_best:
				d_best = d
				best = h
	else:
		var best_v := -INF
		for h in tracked:
			var hist: Array = _hand_hist[h]
			if hist.size() < 2:
				continue
			var drop: float = hist[0][1].y - hist[-1][1].y
			if drop > best_v:
				best_v = drop
				best = h
	return hands[best].global_position


func _finish_calibration() -> void:
	calibrating = false
	keyboard.base_alpha = KEY_ALPHAS[key_alpha_i]
	var f := calibrator.last_fit
	if f.get("ok", false):
		keyboard.place_by_corners(f["left"], f["right"], Vector3.UP, true)
		_calib_base = keyboard.global_transform
		_offset = Vector4.ZERO
		_has_calib = true
		_away = false
		_placed = true
		follower.lost()
		_save_calibration()
		_panel_to_keys()
		_calib_msg = tr("Calibrated with %d points: width %.1f cm (standard %.1f), fit %.1f mm.") % [
			f["n"], f["width"] * 100.0, PianoKeyboard.nominal_width() * 100.0, f["rms"] * 1000.0]
		_log("[calibration] " + _calib_msg)
		_set_state("menu")
	else:
		calibrating = true
		keyboard.base_alpha = 1.0
		ui.set_calib("Calibrate", CALIB_STEPS, tr("Not good enough yet: %s") % str(f.get("why", tr("press a few more keys."))),
			calibrator.samples.size(), false)


func _cancel_calibration() -> void:
	follower.lost_at = -1000000   # and don't warn
	_placed = true   # don't ask again
	calibrating = false
	fine_tune = false
	keyboard.base_alpha = KEY_ALPHAS[key_alpha_i]
	keyboard.global_transform = _calib_before
	_set_state("menu")


func _start_tune() -> void:
	fine_tune = true
	calibrating = false
	_calib_before = keyboard.global_transform
	if not _has_calib or _away:
		_away = false
		_calib_base = keyboard.global_transform
		_offset = Vector4.ZERO
		_has_calib = true
	_set_state("calib")
	_update_tune_text()


func _update_tune_text() -> void:
	ui.set_calib("Adjust",
		"Right stick: left/right and forwards/backwards.\nLeft stick: up/down and rotate.\nLine the keyboard up with the real keys and press Done.",
		tr("Offset %+.1f cm sideways, %+.1f cm depth, %+.1f cm height, %+.1f degrees") % [
			_offset.x * 100, _offset.z * 100, _offset.y * 100, _offset.w], -1, true, true)


func _finish_tune() -> void:
	fine_tune = false
	_save_calibration()
	_set_state("menu")


func _apply_calibration() -> void:
	if not _has_calib:
		return
	keyboard.global_transform = _calib_base * _fine()


func _fine() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(_offset.w)), Vector3(_offset.x, _offset.y, _offset.z))


func _fine_tune(delta: float) -> void:
	var r := Vector2.ZERO
	var l := Vector2.ZERO
	if xr_active:
		r = hands[&"right"].get_vector2("primary")
		l = hands[&"left"].get_vector2("primary")
	else:
		r = Vector2(Input.get_axis("ui_left", "ui_right"), Input.get_axis("ui_down", "ui_up"))
	r = r if r.length() > 0.2 else Vector2.ZERO
	l = l if l.length() > 0.2 else Vector2.ZERO
	if r == Vector2.ZERO and l == Vector2.ZERO:
		return
	_offset.x += r.x * 0.02 * delta
	_offset.z -= r.y * 0.02 * delta
	_offset.y += l.y * 0.01 * delta
	_offset.w -= l.x * 2.0 * delta
	_apply_calibration()
	_update_tune_text()


func _save_calibration() -> void:
	if not _has_calib:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("keyboard", "base", _calib_base)
	cfg.set_value("keyboard", "offset", _offset)
	cfg.save(CALIB_FILE)


func _load_calibration() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CALIB_FILE) != OK:
		_calib_msg = "Not calibrated yet"
		return
	_calib_base = cfg.get_value("keyboard", "base", Transform3D.IDENTITY)
	_offset = cfg.get_value("keyboard", "offset", Vector4.ZERO)
	_has_calib = true
	_calib_msg = "Calibration restored"


# ---------------------------------------------------------------- per frame

var _ft_sum := 0.0
var _ft_n := 0


func _process(delta: float) -> void:
	# Average frame time every 10 s in the log (should be ~13.9 ms at 72 Hz).
	_ft_sum += delta
	_ft_n += 1
	if _ft_sum >= 10.0:
		_log("[perf] average %.1f ms per frame (%d fps)" % [_ft_sum / _ft_n * 1000.0, roundi(_ft_n / _ft_sum)])
		_ft_sum = 0.0
		_ft_n = 0
	if xr_active and Time.get_ticks_msec() - _start_msec > 1500:
		_update_place()
	_update_preview(delta)
	if calibrating and ui_state == "calib" and _cameras_on():
		var p := follower.progress()
		ui.set_calib_progress(p[0], p[1], p[2], delta)
	_update_notice(delta)
	_nav_quiet += delta
	key_nav.show_groups(_nav_groups())
	if wifi.on:
		wifi.set_sound(piano.enabled, piano.volume, key_nav.keys.keys() if key_nav.visible else [])
	_update_fingers()
	_track_hands()
	_update_pointer(delta)
	if fine_tune:
		_fine_tune(delta)
	if _demo:
		_demo_step()
	if ui_state == "lesson":
		session.update(delta)
		if _mod("strict") and session.wrong + session.missed > 0 and not session.done:
			_log("[lesson] mistake: back to the start")
			_start_lesson()
		_play_other_hand()
		if view_mode != 0 and session.song:
			ui.score.set_cursor(score_model.pos16(session.song.seconds_to_ticks(session.t)))
		highway.show_next = not _mod("no_hints")
		highway.bonus = session.mult if show_parts["bonus"] else 1
		var hints := highway.update_view(session.t, session.cursor())
		if _mod("no_hints"):
			hints.clear()
		for n in _hint_notes.keys():
			if not hints.has(n):
				keyboard.set_hint(n, Color.WHITE, 0.0)
		for n in hints.keys():
			keyboard.set_hint(n, hints[n][0], hints[n][1])
		_hint_notes = hints
		_hud_timer -= delta
		if _hud_timer <= 0.0:
			_update_hud()
	elif ui_state == "menu" and _preview_t != INF:
		# The preview shows the notes as well, in the chosen look.
		highway.show_next = true
		highway.bonus = 1
		var shown := highway.update_view(session.notes[0]["start"] + _preview_t, 0)
		for n in _hint_notes.keys():
			if not shown.has(n):
				keyboard.set_hint(n, Color.WHITE, 0.0)
		for n in shown.keys():
			keyboard.set_hint(n, shown[n][0], shown[n][1])
		_hint_notes = shown
	elif not _hint_notes.is_empty():
		keyboard.clear_hints()
		_hint_notes = {}
		highway.clear()


## A controller that is switched off can keep reporting its last pose. Real
## tracking always moves a little, so a pose that is frozen counts as off.
func _is_live(h: StringName, now: int) -> bool:
	var c: XRController3D = hands[h]
	if not c.get_has_tracking_data() or c.position == Vector3.ZERO:
		_hand_pose.erase(h)
		return false
	var last: Array = _hand_pose.get(h, [])
	if last.is_empty() or last[0] != c.transform:
		_hand_pose[h] = [c.transform, now]
		return true
	return now - last[1] < 1500


func _track_hands() -> void:
	var now := Time.get_ticks_msec()
	for h in hands.keys():
		_hand_live[h] = _is_live(h, now)
		dots[h].visible = _hand_live[h]
		var hist: Array = _hand_hist[h]
		hist.append([now, hands[h].global_position])
		while hist.size() > 2 and now - hist[0][0] > 200:
			hist.pop_front()


## Draws ray + cursor and moves the mouse in the panel.
func _update_pointer(delta: float) -> void:
	if not xr_active:
		return
	var active: StringName = &""
	var active_hit := {}
	for h in [&"right", &"left"]:
		var c: XRController3D = hands[h]
		var ray: MeshInstance3D = rays[h]
		var hit := {}
		if _hand_live.get(h, false):
			hit = screen.ray_hit(c.global_position, -c.global_basis.z)
		ray.visible = not hit.is_empty()
		if hit.is_empty():
			continue
		var dist := c.global_position.distance_to(hit["point"])
		ray.scale = Vector3(1, 1, dist)
		ray.position = Vector3(0, 0, -dist / 2.0)
		if active == &"" or h == _pointer_hand:
			active = h
			active_hit = hit
	if active == &"":
		cursor.visible = false
		screen.pointer_leave()
		return
	cursor.visible = true
	cursor.global_position = active_hit["point"]
	screen.pointer_move(active_hit["px"])
	# Stick = scroll the list.
	var stick: Vector2 = hands[active].get_vector2("primary")
	if absf(stick.y) > 0.25 and ui_state in ["menu", "sources"]:
		(ui.songs if ui_state == "menu" else ui.sources).scroll(-stick.y * 900.0 * delta)


func _update_hud(force := false) -> void:
	_hud_timer = 0.1
	var s := session
	var first: float = s.notes[0]["start"] if not s.notes.is_empty() else 0.0
	var dur := s.song.duration if s.song else 1.0
	var counted := s.hits + s.missed + s.wrong
	var fb := s.last_feedback
	var col := AppUI.MUTED
	if s.waiting:
		var names := PackedStringArray()
		if s._gi < s.groups.size():
			for k in s.groups[s._gi]["idx"]:
				if s.notes[k]["state"] == NoteHighway.PENDING:
					names.append(MidiMonitor.note_name(s.notes[k]["pitch"]))
		fb = tr("Waiting for you: %s") % " ".join(names)
		col = AppUI.AMBER
	elif not s.playing and not s.done:
		fb = tr("Play the first note to begin") if s.wait_mode and counted == 0 else tr("Paused: middle pedal or Resume")
	elif s.last_kind == "hit":
		col = AppUI.ACCENT
	elif s.last_kind == "wrong":
		col = AppUI.BAD
	elif s.last_kind == "missed":
		col = AppUI.AMBER
	ui.update_hud({
		"title": s.song.title if s.song else "-",
		"sub": tr("%s / %s  ·  tempo %d%%  ·  %s  ·  %s") % [
			PracticeSession._mmss(maxf(0.0, s.t - first)),
			PracticeSession._mmss(dur - first), roundi(s.speed * 100),
			tr("wait") if s.wait_mode else tr("play along"),
			{-1: tr("both hands"), 0: tr("left hand"), 1: tr("right hand")}[s.practice_hand]],
		"progress": clampf((s.t - first) / maxf(0.1, dur - first), 0.0, 1.0),
		"acc": ("%d%%" % roundi(100.0 * s.hits / counted)) if counted > 0 else "-",
		"feedback": fb,
		"feedback_color": col,
		"playing": s.playing,
		"streak": s.streak, "mult": s.mult, "meter": s.bonus_meter(), "points": s.points,
	})


# ---------------------------------------------------------------- report

func _on_finished(rep: String) -> void:
	print("\n[REPORT]\n", rep, "\n")
	_save_report(rep, false)
	# Keep the best score.
	var acc: float = session.summary.get("acc", 0.0)
	var scores := ConfigFile.new()
	scores.load(SCORES_FILE)
	var key := _score_key(song_index)
	if acc > float(scores.get_value("best", key, -1.0)):
		scores.set_value("best", key, acc)
		scores.save(SCORES_FILE)
		_refresh_song_list()
		ui.set_selected(song_index, session.song.title, _song_info)
	keyboard.clear_hints()
	if _mod("loop"):
		_start_lesson()
		return
	ui.show_results(session.summary)
	_set_state("results")


func _save_report(rep: String, partial: bool) -> void:
	var stamp := Time.get_datetime_string_from_system(false, false).replace(":", "-").replace("T", "_")
	var fname := "%s_%s%s.txt" % [stamp, session.song.title.validate_filename() if session.song else "song", "_partial" if partial else ""]
	for dir in ["user://reports", OS.get_executable_path().get_base_dir().path_join("reports")]:
		DirAccess.make_dir_recursive_absolute(dir)
		var f := FileAccess.open(dir.path_join(fname), FileAccess.WRITE)
		if f:
			f.store_string(rep + "\n")
			f.close()
			_log("[report] saved: " + ProjectSettings.globalize_path(dir.path_join(fname)))


# ---------------------------------------------------------------- language

var _language := ""        # chosen in the menu; empty = system language


## Language: `-- --lang <code>`, otherwise the choice from the menu, otherwise
## the system language, and English if we don't have that one.
func _init_language(args: PackedStringArray) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_FILE) == OK:
		_language = cfg.get_value("view", "language", "")
	var lang := _language if _language != "" else OS.get_locale_language()
	var i := args.find("--lang")
	if i >= 0 and i + 1 < args.size():
		lang = args[i + 1]
	Languages.use(lang)


## Godot translates fixed texts itself; composed texts we build again.
func _set_language(lang: String) -> void:
	_language = Languages.use(lang)
	_select_song(song_index)
	_refresh_diagnostics()


# ---------------------------------------------------------------- settings

func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("practice", "song", songs[song_index].get_file() if not songs.is_empty() else "")
	cfg.set_value("practice", "tempo", session.speed)
	cfg.set_value("practice", "wait", session.wait_mode)
	cfg.set_value("practice", "hand", session.practice_hand)
	cfg.set_value("practice", "keys", key_alpha_i)
	if _sound_chosen:
		cfg.set_value("practice", "sound", piano.enabled)
	cfg.set_value("practice", "volume", piano.volume)
	cfg.set_value("practice", "category", ui.songs.group)
	cfg.set_value("practice", "group_by", ui.songs.by)
	cfg.set_value("practice", "preview", preview_on)
	var look := _look()
	for k: String in look:
		cfg.set_value("look", k, look[k])
	for m in MODIFIERS:
		cfg.set_value("modifiers", m, mods.get(m, false))
	cfg.set_value("game", "modifiers", allow_mods)
	cfg.set_value("game", "fingers", finger_mode)
	for k: String in show_parts:
		cfg.set_value("game", k, show_parts[k])
	cfg.set_value("game", "level", level)
	cfg.set_value("game", "length", length)
	cfg.set_value("view", "language", _language)
	cfg.set_value("view", "hz", _wanted_rate)
	cfg.set_value("view", "follow_piano", follow_on)
	cfg.set_value("midi", "wifi", wifi.on)
	cfg.set_value("view", "mode", view_mode)
	cfg.set_value("view", "screen_dy", screen_dy)
	cfg.set_value("view", "screen_tilt", screen_tilt)
	cfg.save(SETTINGS_FILE)


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_FILE) != OK:
		_set_game("classic")
		return
	var wanted: String = cfg.get_value("practice", "song", "")
	for i in songs.size():
		if songs[i].get_file() == wanted:
			song_index = i
	session.speed = cfg.get_value("practice", "tempo", 1.0)
	session.set_wait_mode(cfg.get_value("practice", "wait", true))
	session.practice_hand = cfg.get_value("practice", "hand", -1)
	key_alpha_i = clampi(cfg.get_value("practice", "keys", 0), 0, KEY_ALPHAS.size() - 1)
	_sound_chosen = cfg.has_section_key("practice", "sound")
	if _sound_chosen:
		piano.enabled = cfg.get_value("practice", "sound")
	piano.volume = cfg.get_value("practice", "volume", 1.0)
	preview_on = cfg.get_value("practice", "preview", true)
	var look := _look()
	for k: String in look:
		_set_look(k, cfg.get_value("look", k, look[k]))
	ui.songs.set_grouping(cfg.get_value("practice", "group_by", "genre"), cfg.get_value("practice", "category", ""))
	for m in MODIFIERS:
		mods[m] = cfg.get_value("modifiers", m, false)
	allow_mods = cfg.get_value("game", "modifiers", true)
	finger_mode = clampi(int(cfg.get_value("game", "fingers", 0)), 0, 2)   # was only on or off before
	for k: String in show_parts:
		show_parts[k] = cfg.get_value("game", k, show_parts[k])
	level = clampi(cfg.get_value("game", "level", SongVariant.FULL), 0, 2)
	length = clampi(cfg.get_value("game", "length", SongVariant.NORMAL), 0, 2)
	highway.fading = _mod("fading")
	_wanted_rate = cfg.get_value("view", "hz", 0.0)
	follow_on = cfg.get_value("view", "follow_piano", false)
	if cfg.get_value("midi", "wifi", false):
		wifi.start()
	view_mode = clampi(cfg.get_value("view", "mode", 2), 0, 2)
	screen_dy = cfg.get_value("view", "screen_dy", 0.0)
	screen_tilt = cfg.get_value("view", "screen_tilt", 0.0)
	keyboard.base_alpha = KEY_ALPHAS[key_alpha_i]


# ---------------------------------------------------------------- log & diagnostics

func _on_raw_midi(text: String) -> void:
	# No notes and pedals in the log (it would get too big), but scans and errors.
	if not text.begins_with("ON ") and not text.begins_with("OFF ") and not text.begins_with("CC"):
		_log(text)


func _log(text: String) -> void:
	var t := (Time.get_ticks_msec() - _start_msec) / 1000.0
	print("[KeySight] %8.3f  %s" % [t, text])


func _refresh_diagnostics() -> void:
	var lines := PackedStringArray()
	lines.append_array(Diagnostics.platform_lines())
	lines.append("")
	lines.append_array(Diagnostics.xr_lines(xr))
	lines.append(tr("Passthrough active: %s") % passthrough_on)
	lines.append("")
	lines.append(tr("MIDI inputs (Godot): %s") % (", ".join(midi.devices) if midi and not midi.devices.is_empty() else tr("none")))
	lines.append(tr("Songs: %d   Calibration: %s") % [songs.size(), tr(_calib_msg)])
	lines.append(tr("Refresh rate: %.0f Hz, available to apps: %s") % [_current_rate(), _refresh_rates()])
	_diag_text = "\n".join(lines)
	ui.set_diag(_diag_text)


func _save_diagnostics() -> void:
	var f := FileAccess.open(DIAG_FILE, FileAccess.WRITE)
	if f:
		f.store_string(_diag_text + "\n")
		f.close()


# ---------------------------------------------------------------- tests

## For screenshots: puts the app in a certain state.
func _test_state(st: String) -> void:
	match st:
		"lesson":
			_start_lesson()
		"look":
			ui._show_tab("look")
		"notice", "notice_done":
			_start_lesson()
			set_process(false)
			for i in 60:
				notice.update("The keys are not on your piano", [0.6, "Keep your head still, just for a moment.", true], false, 0.05)
			if st == "notice_done":
				notice.update("", [], true, 0.05)
		"dock":
			screen.top_level = true
			screen.global_position += Vector3(0.6, 0.3, 0.4)
			_panel_to_keys()
			get_tree().create_timer(1.5).timeout.connect(func() -> void:
				var at := screen.transform
				_layout_screen()
				_log("[demo] docked %s" % (not screen.top_level and at.is_equal_approx(screen.transform))))
		"timing":
			finger_mode = FingerNumbers.KEYS
			_on_ui("game", "arcade")
			_on_ui("mode", false)
			_start_lesson()
			session.playing = false
			session.t = session.notes[0]["start"] - 0.15
			session.mult = _demo_mult
			ui.show_timing(80.0)
			ui._board._timing_age = 0.2
			ui._board.set_process(false)
		"results":
			_start_lesson()
			session.set_wait_mode(false)
			session.playing = true
			# Quickly "play" part of the song with some mistakes.
			var rng := RandomNumberGenerator.new()
			rng.seed = 5
			for i in 4000:
				session.update(1.0 / 60.0)
				for n in session.notes:
					if n["state"] == NoteHighway.PENDING and absf(n["start"] - session.t) < 0.01 and rng.randf() > 0.08:
						session.note_on(n["pitch"], 70)
				if session.done:
					break
			ui.set_calib("Calibrate", CALIB_STEPS, tr("3 points, fit 2.1 mm, width 121.7 cm. A few more keys spread out will be more accurate."), 3, true)
		"search":
			ui.set_calib("Where is your piano?", "Look at the keys, so that you see all of them, and keep your head still for a moment.\nTake your hands off the keys.",
				"", -1, true, true, false, "Use the controller", false)
			ui.show_state("calib")
			ui.set_calib_progress(0.45, "Keep your head still, just for a moment.", true, 9.0)
		"wifi":
			_on_ui("wifi", null)
		"difficulty":
			ui.songs.set_grouping("hard", "Medium")
		"typing":
			ui.songs.set_grouping("composer")
			ui.songs.pad.type("bach min")
			ui.songs.pad.set_typing(true)
		"sources":
			_on_ui("sources", null)
			var at := OS.get_cmdline_user_args().find("--source")
			if at >= 0:
				ui.sources._on_submitted(OS.get_cmdline_user_args()[at + 1])
		"diag":
			_on_ui("diag", null)
		"options":
			ui._show_tab("options")
		"settings":
			_on_key_nav("settings")
		"paused":
			_start_lesson()
			session.playing = false
			_paused_by_keys = true
		"step":
			midi.devices = PackedStringArray(["SL STUDIO MIDI 1"])
			_device_step("known")
		"setup":
			_set_state("setup")
			ui.show_setup("")


# ---------------------------------------------------------------- demo

## Plays the song itself through fake MIDI events, with small timing errors and
## now and then a wrong or missed note (start with: -- --demo).
func _demo_step() -> void:
	if ui_state != "lesson":
		return
	if not session.playing and not session.done:
		session.playing = true
		return
	var t := session.t
	for n in session.notes:
		if n["start"] > t + 0.02:
			break
		if n.get("demo", false) or n["start"] < t - 0.5:
			continue
		n["demo"] = true
		var r := randf()
		if r < 0.05:
			continue   # missed
		var pitch: int = n["pitch"]
		if r < 0.09:
			pitch += 1  # wrong key
		_demo_send(pitch, clampi(n["vel"] + randi_range(-15, 15), 1, 127), true)
		var off_after: float = (n["end"] - n["start"]) / session.speed * randf_range(0.6, 1.0)
		get_tree().create_timer(off_after).timeout.connect(_demo_send.bind(pitch, 0, false))


func _demo_send(pitch: int, vel: int, on: bool) -> void:
	var e := InputEventMIDI.new()
	e.message = MIDI_MESSAGE_NOTE_ON if on else MIDI_MESSAGE_NOTE_OFF
	e.pitch = pitch
	e.velocity = vel
	Input.parse_input_event(e)
