class_name KeyNav
extends Node3D
## Operates the menu from the piano: the five lowest white keys, with a sign on
## each. Holding a key down repeats the step.

signal pressed(what: String)

const KEYS := {21: "song_back", 23: "song_next", 24: "back", 26: "next", 28: "press"}
const SIGNS := {21: "<", 23: ">", 24: "<", 26: ">", 28: "OK"}
const PAUSE_KEYS := [21, 23]     # together: pause a lesson
const REPEAT_AFTER := 0.45
const REPEAT_EVERY := 0.13

var _held := ""
var _held_note := -1
var _wait := 0.0


func _init(keyboard: PianoKeyboard) -> void:
	for note: int in SIGNS:
		_sign(SIGNS[note], Vector3(keyboard.local_x(note), PianoKeyboard.WHITE_HEIGHT + 0.002, -0.022), 30)
	_sign("SONG", Vector3((keyboard.local_x(21) + keyboard.local_x(23)) / 2.0, PianoKeyboard.WHITE_HEIGHT, 0.014), 22)
	_sign("MENU", Vector3(keyboard.local_x(26), PianoKeyboard.WHITE_HEIGHT, 0.014), 22)
	visible = false


func _sign(text: String, at: Vector3, font_size: int) -> void:
	var l := Label3D.new()
	l.text = text
	l.font = load("res://fonts/AtkinsonHyperlegible-Bold.ttf")
	l.font_size = font_size * 3
	l.outline_size = 24
	l.outline_modulate = Color(0.05, 0.06, 0.09)
	l.modulate = AppUI.ACCENT
	l.pixel_size = 0.00016
	l.render_priority = 5
	l.outline_render_priority = 4
	l.position = at
	l.rotation_degrees.x = -90.0
	add_child(l)


## Returns true if the key belongs to the menu right now.
func note_on(note: int) -> bool:
	if not visible or not KEYS.has(note):
		return false
	_held = KEYS[note] if note != 28 else ""
	_held_note = note
	_wait = REPEAT_AFTER
	pressed.emit(KEYS[note])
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
