class_name PlaceNotice
extends VrScreen
## A small sign in the middle of the view, wherever the user looks: the keys are not on the
## piano, and how far the cameras are with putting that right.

const DONE_TIME := 1.3     # s that the good news stays

var _title: Label
var _status: Label
var _bar: ProgressBar
var _panel: PanelContainer
var _sign: Control
var _done := 0.0
var _theme: Theme
var _shown_for := 0.0


func _init(theme: Theme) -> void:
	super(0.56, 0.14)
	_theme = theme
	position = Vector3(0, -0.02, -0.75)
	visible = false


func _ready() -> void:
	super()
	((quad.mesh as QuadMesh).material as StandardMaterial3D).render_priority = 30   # in front of everything
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_panel = PanelContainer.new()
	_panel.theme = _theme
	var box := (_theme.get_stylebox("panel", "PanelContainer") as StyleBoxFlat).duplicate() as StyleBoxFlat
	box.bg_color.a = 1.0
	_panel.add_theme_stylebox_override("panel", box)
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	viewport.add_child(_panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 28)
	_panel.add_child(row)
	_sign = Control.new()
	_sign.custom_minimum_size = Vector2(130, 0)
	_sign.draw.connect(_draw_sign)
	row.add_child(_sign)
	var lines := VBoxContainer.new()
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	lines.add_theme_constant_override("separation", 14)
	row.add_child(lines)
	_title = Label.new()
	_title.theme_type_variation = "Big"
	lines.add_child(_title)
	_bar = ProgressBar.new()
	_bar.max_value = 1.0
	_bar.step = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 22)
	lines.add_child(_bar)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 30)
	lines.add_child(_status)


## An amber triangle, or a green tick when it is done.
func _draw_sign() -> void:
	var c := _sign.size / 2.0
	if _done > 0.0:
		_sign.draw_circle(c, 56, AppUI.ACCENT)
		_sign.draw_polyline([c + Vector2(-26, 2), c + Vector2(-8, 22), c + Vector2(28, -20)], AppUI.BG, 12.0, true)
		return
	var tri := PackedVector2Array([c + Vector2(0, -56), c + Vector2(62, 50), c + Vector2(-62, 50)])
	_sign.draw_colored_polygon(tri, AppUI.AMBER)
	_sign.draw_line(c + Vector2(0, -18), c + Vector2(0, 16), AppUI.BG, 12.0, true)
	_sign.draw_circle(c + Vector2(0, 33), 7, AppUI.BG)


## Every frame. `title` "" = nothing is wrong (any more); `right` = because the piano was found.
func update(title: String, progress: Array, right: bool, delta: float) -> void:
	if title != "":
		if not visible or _done > 0.0:
			_done = 0.0
			_bar.value = 0.0
			_shown_for = 0.0
			_show(true)
		_shown_for += delta
		_title.text = title
		_status.text = progress[1]
		_status.add_theme_color_override("font_color", AppUI.AMBER if progress[2] else AppUI.TEXT)
		_bar.value = lerpf(_bar.value, maxf(progress[0], _bar.value), 1.0 - exp(-5.0 * delta))
		_sign.modulate.a = 0.75 + 0.25 * cos(_shown_for * 6.0)
	elif visible and _done <= 0.0:
		if not right:
			_show(false)
			return
		_done = DONE_TIME
		_bar.value = 1.0
		_sign.modulate.a = 1.0
		_sign.queue_redraw()
		_title.text = "The keys are in place."
		_status.text = ""
	elif visible:
		_done -= delta
		if _done <= 0.0:
			_show(false)


func _show(on: bool) -> void:
	visible = on
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	_sign.queue_redraw()
