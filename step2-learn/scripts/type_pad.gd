class_name TypePad
extends VBoxContainer
## A text field with its own keys, because there is no other keyboard in the headset.
## On the PC you can also just type.

signal changed(text: String)
signal opened(on: bool)
signal submitted(text: String)

const KEYS := ["1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm"]

var text := ""
var typing := false
var hint := "Search":
	set(value):
		hint = value
		_show()
var top := HBoxContainer.new()      # room for more buttons beside the field

var _field: Button
var _clear: Button
var _keys := VBoxContainer.new()


func _init(ui: AppUI, placeholder: String, signs := "", done := "Done") -> void:
	add_theme_constant_override("separation", 8)
	top.add_theme_constant_override("separation", 8)
	add_child(top)
	_field = ui._plain_key("", func() -> void: set_typing(not typing), true)
	_field.custom_minimum_size = Vector2(0, 58)
	_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_field.clip_text = true
	top.add_child(_field)
	_clear = ui._plain_key("×", func() -> void: set_text(""); set_typing(false), true)
	_clear.custom_minimum_size = Vector2(58, 58)
	top.add_child(_clear)
	_keys.add_theme_constant_override("separation", 5)
	add_child(_keys)
	for line: String in KEYS:
		_keys.add_child(_row(ui, Array(line.split("")).map(func(c: String) -> Button: return ui._plain_key(c, type.bind(c)))))
	var last := Array(signs.split("")).map(func(c: String) -> Button: return ui._plain_key(c, type.bind(c))) if signs != "" else []
	last.append(ui._plain_key("␣", type.bind(" ")))
	last.append(ui._plain_key("⌫", erase))
	var ok := ui._plain_key(done, submit, true)
	ok.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_INHERIT
	last.append(ok)
	_keys.add_child(_row(ui, last))
	hint = placeholder
	set_typing(false)


func _row(ui: AppUI, buttons: Array) -> HBoxContainer:
	var row := ui._buttons(buttons)
	row.add_theme_constant_override("separation", 5)
	for b: Button in row.get_children():
		b.theme_type_variation = "Small"
	return ui._stretch(row, 44, 24)


func set_typing(on: bool) -> void:
	typing = on
	_keys.visible = on
	_show()
	opened.emit(on)


func submit() -> void:
	set_typing(false)
	submitted.emit(text)


func set_text(t: String) -> void:
	text = t.lstrip(" ").left(200)
	_show()
	changed.emit(text)


func type(t: String) -> void:
	set_text(text + t)


func erase() -> void:
	set_text(text.left(-1))


## A key of the PC's keyboard.
func key(k: InputEventKey) -> void:
	match k.keycode:
		KEY_BACKSPACE: erase()
		KEY_ENTER, KEY_KP_ENTER: submit()
		KEY_ESCAPE: set_typing(false)
		KEY_V when k.ctrl_pressed: type(DisplayServer.clipboard_get().get_slice("\n", 0))
		_:
			if k.unicode >= 32 and not k.ctrl_pressed:
				type(char(k.unicode))


func _show() -> void:
	if _field == null:
		return
	var plain := text != "" or typing
	_field.text = text + ("|" if typing else "") if plain else hint
	_field.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED if plain else Node.AUTO_TRANSLATE_MODE_INHERIT
	_clear.visible = plain
