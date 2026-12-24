class_name KeyNav
extends Node3D
## Operates KeySight from the piano: some white keys around the middle get a coloured
## plate, and in front of them stands what they do and how it is set now.
## Holding a key down repeats the step, where that makes sense.

signal pressed(what: String)

const REPEAT_AFTER := 0.45
const REPEAT_EVERY := 0.13
const REPEATS := ["song_back", "song_next", "slower", "faster", "vol_down", "vol_up"]
const PLATE := Color(0.13, 0.15, 0.20, 0.92)

static var PAUSE_KEYS := []      # the two lowest white keys, together: pause a lesson

var keys := {}                   # note -> what it does right now
var _shown := []
var _held := ""
var _held_note := -1
var _wait := 0.0


func _init() -> void:
	visible = false
	update_pause_keys()


static func update_pause_keys() -> void:
	PAUSE_KEYS = [PianoKeyboard.LOWEST_NOTE, white_from(PianoKeyboard.LOWEST_NOTE, 1)]


## The white key so many white keys further.
static func white_from(note: int, steps: int) -> int:
	while steps != 0:
		note += signi(steps)
		if not PianoKeyboard.is_black(note):
			steps -= signi(steps)
	return note


## The C closest to the middle of this keyboard.
static func middle() -> int:
	return floori(((PianoKeyboard.LOWEST_NOTE + PianoKeyboard.HIGHEST_NOTE) / 2.0 + 5.5) / 12.0) * 12


## Shows these groups (those this keyboard has keys for). The style is true for the main
## key, "on" for a switch that is on, otherwise false: [[caption, value, style, [[white keys from the middle, sign, what], ...]], ...].
func show_groups(groups: Array) -> void:
	visible = not groups.is_empty()
	if groups == _shown:
		return
	_shown = groups.duplicate(true)
	keys = {}
	for c in get_children():
		remove_child(c)
		c.queue_free()
	for g: Array in groups:
		if not g[3].all(func(k: Array) -> bool: return k.size() > 3 or _exists(k[0])):
			continue
		var main: bool = g[2] is bool and g[2]
		var lit := main or g[2] is String
		var sum := 0.0
		for k: Array in g[3]:
			var note: int = k[0] if k.size() > 3 else white_from(middle(), k[0])   # with a fourth entry: the note itself
			var x := PianoKeyboard.key_center_x(note) - PianoKeyboard.nominal_width() / 2.0
			sum += x
			if k[2] != "":
				keys[note] = k[2]
			_plate(x, AppUI.ACCENT if lit else PLATE)
			if k[1] != "":
				_text(k[1], Vector3(x, PianoKeyboard.WHITE_HEIGHT + 0.0022, -0.026), 34, AppUI.ACCENT_DARK if lit else Color.WHITE, -90.0)
		var at := Vector3(sum / g[3].size(), PianoKeyboard.WHITE_HEIGHT, 0.012)
		_text(g[0], at, 34 if main else 24, AppUI.ACCENT, -60.0)
		if g[1] != "":
			_text(g[1], at + Vector3(0, -0.006, 0.011), 24, Color.WHITE, -60.0)


func _exists(steps: int) -> bool:
	var note := white_from(middle(), steps)
	return note >= PianoKeyboard.LOWEST_NOTE and note <= PianoKeyboard.HIGHEST_NOTE


func _plate(x: float, color: Color) -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	mat.render_priority = 3
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(PianoKeyboard.WHITE_WIDTH - 0.003, 0.046)
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Vector3(x, PianoKeyboard.WHITE_HEIGHT + 0.0012, -0.026)
	add_child(mi)


func _text(text: String, at: Vector3, font_size: int, color: Color, tilt: float) -> void:
	var l := Label3D.new()
	l.text = text
	l.font = load("res://fonts/AtkinsonHyperlegible-Bold.ttf")
	l.font_size = font_size * 3
	l.outline_size = 0 if color == AppUI.ACCENT_DARK else 24
	l.outline_modulate = Color(0.05, 0.06, 0.09)
	l.modulate = color
	l.pixel_size = 0.00013
	l.render_priority = 5
	l.outline_render_priority = 4
	l.position = at
	l.rotation_degrees.x = tilt
	add_child(l)


## Returns true if the key operates something right now.
func note_on(note: int) -> bool:
	if not visible or not keys.has(note):
		return false
	var what: String = keys[note]
	_held = what if what in REPEATS else ""
	_held_note = note
	_wait = REPEAT_AFTER
	pressed.emit(what)
	return true


func note_off(note: int) -> void:
	if note == _held_note:
		_held = ""


func _process(delta: float) -> void:
	if _held == "" or not visible:
		_held = ""
		return
	_wait -= delta
	if _wait <= 0.0:
		_wait = REPEAT_EVERY
		pressed.emit(_held)
