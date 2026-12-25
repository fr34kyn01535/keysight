class_name AppUI
extends Control
## KeySight's user interface: menu, lesson bar, results card,
## calibration and diagnostics. Plain Control nodes; VrScreen puts them in the 3D world.

signal action(id: String, arg: Variant)

const W := 1800
const H := 720

const BG := Color(0.07, 0.08, 0.11, 0.86)
const TILE := Color(1, 1, 1, 0.06)
const TEXT := Color(0.95, 0.96, 0.98)
const MUTED := Color(0.66, 0.70, 0.78)
const ACCENT := Color("3ddc97")
const ACCENT_DARK := Color("0e2a20")
const AMBER := Color("ffc145")
const BAD := Color("ff5a5a")

## id, name, explanation, number of the picture (LookIcon "mod"). Picture 1 belongs to "fading",
## notes that disappear before the keys: the highway can do it, it just isn't offered at the moment.
const MODIFIERS := [
	["accompany", "App plays the other hand", "When you practise one hand, the app plays the notes of the other.", 0],
	["no_hints", "Don't light up the keys", "The keys give no help, only the notes do.", 2],
	["strict", "Restart on a mistake", "One wrong or missed note and the song starts again.", 3],
	["loop", "Repeat the song", "At the end the song starts over.", 4],
]

var font_regular: FontFile
var font_bold: FontFile

var _states := {}
var _song_title: Label
var _song_info: Label
var _seg := {}             # name -> {value: Button}
var _tempo_label: Button
var _keys_btn: Button
var _pass_btn: Button
var _hz_btn: Button
var _sound_btn: Button
var _volume_label: Button
var _mod_btns := {}
var _look_btns := {}
var _explain_title: Label
var _explain_text: Label
var _focus: Button            # chosen with the piano or the arrow keys
var _ring: Panel
var _allow_btn: Button
var _part_btns := {}
var _game_text: Label
var _board: ComboBoard


## How a note was timed; NAN: there is nothing to say about it (wait mode).
func show_timing(dt_ms: float) -> void:
	if not is_nan(dt_ms):
		_board.show_timing(dt_ms)


func clear_timing() -> void:
	_board.clear_timing()


var _icons: Array[LookIcon] = []
var _tabs := {}
var songs: SongList
var sources: SourcesPage
var _preview_btn: Button
var _calib_btn: Button
var _hud := {}
var _res := {}
var _cal := {}
var _diag_label: Label
var _updating := false
var score: ScoreView
var score_enabled := true
var _state := "menu"


func _init() -> void:
	size = Vector2(W, H)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	font_regular = load("res://fonts/AtkinsonHyperlegible-Regular.ttf")
	font_bold = load("res://fonts/AtkinsonHyperlegible-Bold.ttf")
	for f in [font_regular, font_bold]:
		f.multichannel_signed_distance_field = true
		f.msdf_pixel_range = 12
	theme = _make_theme()
	_build_menu()
	_build_hud()
	_build_results()
	_build_calib()
	_build_setup()
	_build_step()
	_build_diag()
	_states["sources"] = _full_panel()
	sources = SourcesPage.new(self)
	_states["sources"].add_child(sources)
	score = ScoreView.new()
	score.position = Vector2(0, 128 + 12)
	score.size = Vector2(W, H - 128 - 12)
	add_child(score)
	_board = ComboBoard.new(font_bold)
	_board.position = Vector2(0, 128)
	_board.size = Vector2(W, H - 128)
	add_child(_board)
	_ring = Panel.new()
	_ring.add_theme_stylebox_override("panel", _box(Color(0, 0, 0, 0), 18, 0, Color.WHITE, 5))
	_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ring.visible = false
	add_child(_ring)
	show_state("menu")


# ---------------------------------------------------------------- without a pointer

func _reachable(with_songs: bool) -> Array[Button]:
	var list: Array[Button] = []
	for b: Button in _states[_state].find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and not b.disabled and (with_songs or not _in_list(b)):
			list.append(b)
	return list


func _in_list(b: Button) -> bool:
	return b.theme_type_variation in [&"SongRow", &"GroupRow"]


## Start with the button you most likely want: Start, Restart, Done ...
func _focus_first() -> void:
	var list := _reachable(false)
	for b in list:
		if b.theme_type_variation == "Primary":
			_set_focus(b)
			return
	if not list.is_empty():
		_set_focus(list[0])


func _has_focus() -> bool:
	return is_instance_valid(_focus) and _focus.is_visible_in_tree() and not _focus.disabled


func _set_focus(b: Button) -> void:
	_focus = b
	_ring.visible = b != null
	if b != null and _in_list(b):
		scroll_to(b)
	_explain(null)


## The text field of the page that is shown, or null.
func pad() -> TypePad:
	return {"menu": songs.pad, "sources": sources.pad}.get(_state)


## One button on or back, through the whole panel. In the menu the songs have keys of their own.
func focus_step(step: int) -> void:
	var list := _reachable(_state != "menu" or songs.pad.typing)
	if not _has_focus() or not list.has(_focus):
		_focus_first()
	else:
		_set_focus(list[posmod(list.find(_focus) + step, list.size())])


## To the nearest button in a direction (arrow keys).
func focus_towards(dir: Vector2) -> void:
	if not _has_focus():
		_focus_first()
		return
	var from := _focus.get_global_rect().get_center()
	var in_songs := _in_list(_focus)
	var best: Button = null
	var best_cost := INF
	for b in _reachable(true):
		if b == _focus:
			continue
		var to := b.get_global_rect().get_center()
		if _in_list(b) and not (in_songs and dir.x == 0.0) and not _list_of(b).get_global_rect().has_point(to):
			continue   # scrolled out of sight
		var along := (to - from).dot(dir)
		var cost := along + 2.5 * absf((to - from).dot(dir.orthogonal()))
		if along > 5.0 and cost < best_cost:
			best = b
			best_cost = cost
	if best != null:
		_set_focus(best)


func focus_press() -> void:
	if not _has_focus():
		_focus_first()
	if not _has_focus():
		return
	var b := _focus
	if b.toggle_mode:
		b.button_pressed = b.button_group != null or not b.button_pressed
	b.pressed.emit()


func _process(_delta: float) -> void:
	if _focus == null:
		return
	if not _has_focus():
		_set_focus(null)
		return
	var r := _focus.get_global_rect().grow(5)
	_ring.position = r.position
	_ring.size = r.size


# ---------------------------------------------------------------- theme

func _box(bg: Color, radius: int, pad: int, border := Color(0, 0, 0, 0), bw := 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(pad)
	s.anti_aliasing = true
	if bw > 0:
		s.border_color = border
		s.set_border_width_all(bw)
	return s


func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font = font_regular
	t.default_font_size = 32
	t.set_stylebox("panel", "PanelContainer", _box(BG, 28, 30))
	t.set_color("font_color", "Label", TEXT)
	# Buttons
	t.set_stylebox("normal", "Button", _box(TILE, 16, 14))
	t.set_stylebox("hover", "Button", _box(Color(1, 1, 1, 0.14), 16, 14, ACCENT, 3))
	t.set_stylebox("pressed", "Button", _box(ACCENT, 16, 14))
	t.set_stylebox("hover_pressed", "Button", _box(ACCENT.lightened(0.15), 16, 14, Color.WHITE, 3))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_stylebox("disabled", "Button", _box(Color(1, 1, 1, 0.03), 16, 14))
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", ACCENT_DARK)
	t.set_color("font_hover_pressed_color", "Button", ACCENT_DARK)
	t.set_color("font_disabled_color", "Button", Color(1, 1, 1, 0.3))
	t.set_font_size("font_size", "Button", 30)
	# Large main button
	t.set_type_variation("Primary", "Button")
	t.set_stylebox("normal", "Primary", _box(ACCENT, 22, 18))
	t.set_stylebox("hover", "Primary", _box(ACCENT.lightened(0.18), 22, 18, Color.WHITE, 4))
	t.set_stylebox("pressed", "Primary", _box(ACCENT.darkened(0.2), 22, 18))
	t.set_color("font_color", "Primary", ACCENT_DARK)
	t.set_color("font_hover_color", "Primary", ACCENT_DARK)
	t.set_font("font", "Primary", font_bold)
	t.set_font_size("font_size", "Primary", 46)
	t.set_type_variation("Small", "Button")
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		if t.has_stylebox(st, "Button"):
			var small: StyleBoxFlat = t.get_stylebox(st, "Button").duplicate()
			small.content_margin_left = 3
			small.content_margin_right = 3
			t.set_stylebox(st, "Small", small)
	# Button with a drawing above its text
	t.set_type_variation("Picture", "Button")
	t.set_font_size("font_size", "Picture", 23)
	for st in [["normal", TILE, Color(0, 0, 0, 0), 0], ["hover", Color(1, 1, 1, 0.14), ACCENT, 3], ["pressed", ACCENT, ACCENT, 3], ["hover_pressed", ACCENT.lightened(0.15), Color.WHITE, 3]]:
		var box := _box(st[1], 14, 6, st[2], st[3])
		box.content_margin_top = 88
		t.set_stylebox(st[0], "Picture", box)
	# Song row
	t.set_type_variation("SongRow", "Button")
	t.set_stylebox("normal", "SongRow", _box(Color(0, 0, 0, 0), 14, 12))
	t.set_stylebox("hover", "SongRow", _box(Color(1, 1, 1, 0.10), 14, 12, ACCENT, 2))
	t.set_stylebox("pressed", "SongRow", _box(Color(ACCENT, 0.22), 14, 12, ACCENT, 2))
	t.set_stylebox("hover_pressed", "SongRow", _box(Color(ACCENT, 0.30), 14, 12, ACCENT, 3))
	# Heading of a group of songs
	t.set_type_variation("GroupRow", "Button")
	t.set_stylebox("normal", "GroupRow", _box(TILE, 14, 12))
	t.set_stylebox("hover", "GroupRow", _box(Color(1, 1, 1, 0.14), 14, 12, ACCENT, 2))
	t.set_stylebox("pressed", "GroupRow", _box(Color(1, 1, 1, 0.12), 14, 12))
	t.set_stylebox("hover_pressed", "GroupRow", _box(Color(1, 1, 1, 0.18), 14, 12, ACCENT, 2))
	# Labels
	t.set_type_variation("Logo", "Label")
	t.set_font("font", "Logo", font_bold)
	t.set_font_size("font_size", "Logo", 50)
	t.set_color("font_color", "Logo", ACCENT)
	t.set_type_variation("H2", "Label")
	t.set_font("font", "H2", font_bold)
	t.set_font_size("font_size", "H2", 42)
	t.set_type_variation("Muted", "Label")
	t.set_font_size("font_size", "Muted", 28)
	t.set_color("font_color", "Muted", MUTED)
	t.set_type_variation("Caption", "Label")
	t.set_font("font", "Caption", font_bold)
	t.set_font_size("font_size", "Caption", 26)
	t.set_color("font_color", "Caption", MUTED)
	t.set_type_variation("Big", "Label")
	t.set_font("font", "Big", font_bold)
	t.set_font_size("font_size", "Big", 40)
	t.set_type_variation("Tile", "PanelContainer")
	t.set_stylebox("panel", "Tile", _box(TILE, 18, 18))
	t.set_type_variation("Hud", "PanelContainer")
	t.set_stylebox("panel", "Hud", _box(BG, 24, 18))
	# Progress bar
	t.set_stylebox("background", "ProgressBar", _box(Color(1, 1, 1, 0.10), 8, 0))
	t.set_stylebox("fill", "ProgressBar", _box(ACCENT, 8, 0))
	# Scroll bar, narrow and calm
	var grab := _box(Color(1, 1, 1, 0.25), 6, 0)
	grab.content_margin_left = 6
	grab.content_margin_right = 6
	t.set_stylebox("grabber", "VScrollBar", grab)
	t.set_stylebox("grabber_highlight", "VScrollBar", _box(Color(1, 1, 1, 0.4), 6, 0))
	t.set_stylebox("grabber_pressed", "VScrollBar", _box(ACCENT, 6, 0))
	t.set_stylebox("scroll", "VScrollBar", _box(Color(1, 1, 1, 0.04), 6, 0))
	return t


# ---------------------------------------------------------------- helpers

func _label(text: String, variation := "", size := 0) -> Label:
	var l := Label.new()
	l.text = text
	if variation != "":
		l.theme_type_variation = variation
	if size > 0:
		l.add_theme_font_size_override("font_size", size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _button(text: String, id: String, arg: Variant = null, variation := "") -> Button:
	var b := Button.new()
	b.text = text
	if variation != "":
		b.theme_type_variation = variation
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func() -> void:
		if not _updating:
			action.emit(id, arg))
	return b


func _full_panel(variation := "") -> PanelContainer:
	var p := PanelContainer.new()
	if variation != "":
		p.theme_type_variation = variation
	p.position = Vector2.ZERO
	p.size = Vector2(W, H)
	add_child(p)
	return p


## Segment buttons (one active at a time).
func _segmented(name: String, options: Array, colors := {}) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var group := ButtonGroup.new()
	_seg[name] = {}
	for o in options:
		var b := _button(o[1], name, o[0])
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(170, 64)
		if colors.has(o[0]):
			b.add_theme_color_override("font_color", colors[o[0]])
		box.add_child(b)
		_seg[name][o[0]] = b
	return box


func _row(caption: String, content: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 18)
	var c := _label(caption, "Caption")
	c.custom_minimum_size = Vector2(150, 0)
	c.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r.add_child(c)
	r.add_child(content)
	return r


## `texts`: [[text, size, stretch, colour or nothing], ...] side by side on the button.
func fill_row(b: Button, texts: Array, as_is: bool) -> void:
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 16
	row.offset_right = -16
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for t: Array in texts:
		var l := _label(t[0], "" if t[2] > 0.0 else "Muted", t[1])
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		if t[2] > 0.0:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.clip_text = true
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if as_is:
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.visible = t[0] != ""
		if t[0].ends_with("%"):
			l.add_theme_color_override("font_color", ACCENT)
		if t.size() > 3:                             # the difficulty, in a column of its own
			l.add_theme_color_override("font_color", t[3])
			l.custom_minimum_size = Vector2(34, 0)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(l)
	b.add_child(row)


func note_label(text: String) -> Label:
	var l := _label(text, "Muted", 25)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size = Vector2(0, 50)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


func _list_of(b: Control) -> ScrollContainer:
	var p := b.get_parent()
	while p != null and not p is ScrollContainer:
		p = p.get_parent()
	return p


func scroll_to(b: Control) -> void:
	if is_inside_tree():   # the list gets its height a few frames after it is filled
		await get_tree().process_frame
		await get_tree().process_frame
	if is_instance_valid(b) and b.is_inside_tree():
		_list_of(b).ensure_control_visible(b)


func _spacer(h: int) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


# ---------------------------------------------------------------- menu

## Three columns: how you play (left), which song (middle), start (right).
func _build_menu() -> void:
	var p := _full_panel()
	_states["menu"] = p
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 34)
	p.add_child(h)
	var left := _column(h, 490)
	var middle := _column(h, 640)
	var right := _column(h, 0)

	left.add_child(_label("KeySight", "Logo"))
	left.add_child(_stretch(_segmented("tab", [["mods", "Modifiers"], ["look", "Look"], ["options", "Options"]]), 56))
	for tab in ["mods", "look", "options"]:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 10)
		box.size_flags_vertical = Control.SIZE_EXPAND_FILL
		left.add_child(box)
		_tabs[tab] = box
	_build_modifiers(_tabs["mods"])
	_build_look(_tabs["look"])
	_build_options(_tabs["options"])
	action.connect(func(id: String, arg: Variant) -> void:
		if id == "tab":
			_show_tab(arg))
	_show_tab("mods")

	songs = SongList.new(self)
	songs.chosen.connect(func(i: int) -> void: action.emit("song", i))
	middle.add_child(songs)

	_song_title = _label("-", "H2")
	_song_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_song_title.max_lines_visible = 2
	_song_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	right.add_child(_song_title)
	_song_info = _label("", "Muted")
	_song_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_song_info)
	var grow := _spacer(0)
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(grow)
	right.add_child(_pictures("game", ["Arcade", "Classic"], "game", "", 118, ["arcade", "classic"]))
	_game_text = _label("", "Muted", 24)
	_game_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_game_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_game_text)
	right.add_child(_pair("LEVEL", _segmented("level", [[0, "Easy"], [1, "Medium"], [2, "Full"]]),
		"LENGTH", _segmented("length", [[0, "Short"], [1, "Normal"], [2, "Long"]])))
	right.add_child(_pair("HANDS", _segmented("hand", [[-1, "Both"], [0, "Left"], [1, "Right"]], {0: TEXT, 1: TEXT}),
		"MODE", _segmented("mode", [[true, "Wait"], [false, "Play along"]])))
	var start := _button("Start", "start", null, "Primary")
	start.custom_minimum_size = Vector2(0, 92)
	right.add_child(start)


## Two captions side by side, each with its row of buttons.
func _pair(caption_a: String, a: HBoxContainer, caption_b: String, b: HBoxContainer) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	for half: Array in [[caption_a, a], [caption_b, b]]:
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_constant_override("separation", 6)
		v.add_child(_label(half[0], "Caption"))
		for btn: Button in _stretch(half[1], 56, 20).get_children():
			btn.clip_text = true
			btn.theme_type_variation = "Small"
		half[1].add_theme_constant_override("separation", 5)
		v.add_child(half[1])
		row.add_child(v)
	return row


func _column(parent: Control, width: int) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.custom_minimum_size = Vector2(width, 0)
	c.add_theme_constant_override("separation", 12)
	if width == 0:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(c)
	return c


## Buttons of a row share the width equally.
func _stretch(row: HBoxContainer, height: int, font := 27) -> HBoxContainer:
	for b: Control in row.get_children():
		b.custom_minimum_size = Vector2(0, height)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_stretch_ratio = 1.0
		b.add_theme_font_size_override("font_size", font)
	return row


func _buttons(list: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	for b: Button in list:
		row.add_child(b)
	return _stretch(row, 62, 26)


func _toggle(text: String, id: String, arg: Variant = null) -> Button:
	var b := _button(text, id, arg)
	b.toggle_mode = true
	return b


func _show_tab(tab: String) -> void:
	for k: String in _tabs:
		_tabs[k].visible = k == tab
		_seg["tab"][k].set_pressed_no_signal(k == tab)


func _build_modifiers(box: VBoxContainer) -> void:
	_tempo_label = _button("100%", "tempo_reset")
	box.add_child(_label("PRACTICE SPEED", "Caption"))
	box.add_child(_buttons([_button("-", "slower"), _tempo_label, _button("+", "faster")]))
	_tempo_label.size_flags_stretch_ratio = 2.2
	box.add_child(_spacer(4))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	box.add_child(grid)
	for i in MODIFIERS.size():
		var m: Array = MODIFIERS[i]
		var b := _toggle("", "mod", m[0])
		b.custom_minimum_size = Vector2(156, 112)
		_add_icon(b, "mod", m[3], -7)
		b.mouse_entered.connect(_explain.bind(b))
		b.mouse_exited.connect(_explain.bind(null))
		b.set_meta("explain", [m[1], m[2]])
		grid.add_child(b)
		_mod_btns[m[0]] = b
	box.add_child(_spacer(4))
	_explain_title = _label("", "", 30)
	_explain_text = _label("", "Muted", 25)
	for l: Label in [_explain_title, _explain_text]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(l)


## One place under the pictures says what a modifier does; without a picture
## under the pointer it lists the ones that are on.
func _explain(b: Button) -> void:
	if b == null and _focus != null and _focus.has_meta("explain"):
		b = _focus
	if b != null:
		_explain_title.text = tr(b.get_meta("explain")[0])
		_explain_text.text = tr(b.get_meta("explain")[1])
		return
	if _allow_btn != null and not _allow_btn.button_pressed:
		_explain_title.text = tr("Modifiers are off")
		_explain_text.text = tr("Switch on \"Allow modifiers\" in the options, or choose Arcade.")
		return
	var on := PackedStringArray()
	for m: Array in MODIFIERS:
		if _mod_btns[m[0]].button_pressed:
			on.append(tr(m[1]))
	_explain_title.text = tr("No modifiers") if on.is_empty() else ""
	_explain_text.text = tr("Point at a picture to see what it does.") if on.is_empty() else "\n".join(on)


func _add_icon(b: Button, kind: String, i: int, bottom: int) -> LookIcon:
	var icon := LookIcon.new(kind, i)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.offset_left = 7
	icon.offset_right = -7
	icon.offset_top = 7
	icon.offset_bottom = bottom
	b.add_child(icon)
	_icons.append(icon)
	return icon


## Buttons with a drawing. The value goes to `id`, as it is or as {key: value}.
func _pictures(kind: String, texts: Array, id: String, key: String, height: int, values := []) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_seg[kind] = {}
	for i in texts.size():
		var b := _toggle(texts[i], id, values[i] if not values.is_empty() else (i if key == "" else {key: i}))
		if texts[i] != "":
			b.theme_type_variation = "Picture"   # leaves room for the drawing above the text
		b.custom_minimum_size = Vector2(0, height)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		_add_icon(b, kind, i, -7 if texts[i] == "" else -36)
		row.add_child(b)
		_seg[kind][i] = b
	return row


func _build_look(box: VBoxContainer) -> void:
	box.add_child(_pictures("view", ["Falling", "Score", "Both"], "view", "", 92))
	box.add_child(_label("COLOURS", "Caption"))
	box.add_child(_pictures("palette", ["", "", "", "", "", ""], "look", "palette", 48))
	box.add_child(_label("NOTES", "Caption"))
	box.add_child(_pictures("style", ["", "", "", ""], "look", "style", 56))
	var row := []
	for e in [["glow", "Glow"], ["beams", "Beams"], ["sparks", "Sparks"]]:
		_look_btns[e[0]] = _toggle(e[1], "look_toggle", e[0])
		row.append(_look_btns[e[0]])
	row.append(_button("Random", "look_random"))
	box.add_child(_stretch(_buttons(row), 50, 23))
	box.add_child(_label("FINGER NUMBERS", "Caption"))
	var ways := []
	for i in FingerNumbers.NAMES.size():
		ways.append([i, FingerNumbers.NAMES[i]])
	box.add_child(_stretch(_segmented("fingers", ways), 50, 23))


func refresh_look() -> void:
	for i in _icons:
		i.queue_redraw()
	score.queue_redraw()


func _build_options(box: VBoxContainer) -> void:
	_sound_btn = _toggle("Sound", "sound")
	_volume_label = _button("100%", "volume", 1.0)
	box.add_child(_buttons([_sound_btn, _button("-", "volume", -0.1), _volume_label, _button("+", "volume", 0.1)]))
	_sound_btn.size_flags_stretch_ratio = 1.6
	_pass_btn = _toggle("Passthrough", "pass")
	_keys_btn = _button("Keys", "keys")
	box.add_child(_buttons([_pass_btn, _keys_btn]))
	_calib_btn = _toggle("Calibrate", "calib")
	box.add_child(_buttons([_calib_btn, _button("Adjust", "tune")]))
	_hz_btn = _toggle("Hz", "hz")
	# Every translation supplies the language's own name here: "Deutsch", "Nederlands", ...
	box.add_child(_buttons([_hz_btn, _button("English", "lang"), _button("Diagnostics", "diag")]))
	_follow_btn = _toggle("Follow the piano", "follow")
	_follow_btn.tooltip_text = "The headset's cameras keep the keys in place"
	_wifi_btn = _toggle("Piano over Wi-Fi", "wifi")
	box.add_child(_buttons([_follow_btn, _wifi_btn]))
	_preview_btn = _toggle("Song preview", "preview")
	_allow_btn = _toggle("Allow modifiers", "allow_mods")
	box.add_child(_buttons([_preview_btn, _allow_btn]))
	for e in [["streak", "Notes in a row"], ["points", "Points"], ["bonus", "Bonus meter"]]:
		_part_btns[e[0]] = _toggle(e[1], "part", e[0])
	box.add_child(_buttons([_part_btns["streak"], _part_btns["points"], _part_btns["bonus"]]))
	for row in box.get_children():
		if row is HBoxContainer:
			_stretch(row, 45, 23)
			for b: Button in row.get_children():
				b.theme_type_variation = "Small"
				b.clip_text = true
	box.add_theme_constant_override("separation", 7)
	_sound_btn.size_flags_stretch_ratio = 1.6
	_part_btns["streak"].size_flags_stretch_ratio = 1.7
	_part_btns["bonus"].size_flags_stretch_ratio = 1.3


func set_selected(i: int, title: String, info: String) -> void:
	songs.select(i)
	_song_title.text = title
	_song_info.text = info


func set_options(o: Dictionary) -> void:
	_updating = true
	if _seg["mode"].has(o["wait"]):
		_seg["mode"][o["wait"]].button_pressed = true
	var look: Dictionary = o["look"]
	for g: Array in [["view", o["view"]], ["palette", look["palette"]], ["style", look["style"]]]:
		for i: int in _seg[g[0]]:
			_seg[g[0]][i].set_pressed_no_signal(i == g[1])
	for k: String in _look_btns:
		_look_btns[k].set_pressed_no_signal(look[k])
	var pair: Array = NoteHighway.PALETTES[look["palette"]]
	for h in 2:
		_seg["hand"][h].add_theme_color_override("font_color", pair[h].lightened(0.2))
	refresh_look()
	for g: Array in [["level", o["level"]], ["length", o["length"]], ["game", o["game"]]]:
		for i: Variant in _seg[g[0]]:
			_seg[g[0]][i].set_pressed_no_signal(str(["arcade", "classic"][i]) == g[1] if g[0] == "game" else i == g[1])
	_game_text.text = {"arcade": "Points, bonus and sparks, no sheet music", "classic": "Sheet music, calm, no modifiers"}.get(o["game"], "Your own mix (see Look and Options)")
	_allow_btn.set_pressed_no_signal(o["allow_mods"])
	for k: int in _seg["fingers"]:
		_seg["fingers"][k].set_pressed_no_signal(k == o["fingers"])
	for k: String in _part_btns:
		_part_btns[k].set_pressed_no_signal(o["parts"][k])
	_board.parts = o["parts"]
	_show_parts()
	if _seg["hand"].has(o["hand"]):
		_seg["hand"][o["hand"]].button_pressed = true
	_tempo_label.text = "%d%%  ·  %d BPM" % [roundi(o["speed"] * 100), roundi(o["bpm"] * o["speed"])]
	_keys_btn.text = tr("Keys: %s") % tr(o["keys"])
	_hz_btn.text = o.get("hz_text", "Hz")
	_hz_btn.disabled = o.get("hz_disabled", true)
	_hz_btn.tooltip_text = o.get("hz_note", "")
	_pass_btn.button_pressed = o["passthrough"]
	_follow_btn.set_pressed_no_signal(o["follow"])
	_follow_btn.disabled = not o["follow_available"]
	_follow_btn.text = o["follow_text"]
	_wifi_btn.set_pressed_no_signal(o["wifi"])
	_sound_btn.button_pressed = o["sound"]
	_preview_btn.button_pressed = o["preview"]
	_preview_btn.disabled = o["sound_disabled"]
	for m: String in _mod_btns:
		_mod_btns[m].set_pressed_no_signal(o["mods"].get(m, false))
		_mod_btns[m].disabled = not o["allow_mods"]
	if not _mod_btns.values().any(func(b: Button) -> bool: return b.is_hovered()):
		_explain(null)
	_mod_btns["accompany"].disabled = not o["allow_mods"] or o["sound_disabled"] or o["hand"] < 0   # nothing to play when you play both hands
	for m: String in _mod_btns:
		_mod_btns[m].get_child(0).modulate.a = 0.35 if _mod_btns[m].disabled else 1.0
	_volume_label.text = "%d%%" % roundi(o["volume"] * 100)
	if o["calib"] and not _calib_btn.button_pressed:
		_show_tab("options")
	_calib_btn.button_pressed = o["calib"]   # lit when calibrating is the next thing to do
	_sound_btn.disabled = o["sound_disabled"]
	_updating = false


# ---------------------------------------------------------------- lesson bar

func _build_hud() -> void:
	var p := PanelContainer.new()
	p.theme_type_variation = "Hud"
	p.position = Vector2(0, 0)   # lesson bar at the top, score below it
	p.size = Vector2(W, 128)
	add_child(p)
	_states["lesson"] = p
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 26)
	p.add_child(h)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(400, 0)
	left.clip_contents = true
	left.add_theme_constant_override("separation", 0)
	_hud["title"] = _label("-", "", 32)
	_hud["title"].add_theme_font_override("font", font_bold)
	_hud["title"].clip_text = true
	_hud["title"].text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hud["sub"] = _label("", "Muted", 26)
	_hud["title"].auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	left.add_child(_hud["title"])
	left.add_child(_hud["sub"])
	h.add_child(left)
	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.alignment = BoxContainer.ALIGNMENT_CENTER
	mid.add_theme_constant_override("separation", 10)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 14)
	bar.max_value = 1.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud["bar"] = bar
	mid.add_child(bar)
	_hud["feedback"] = _label("", "", 28)
	mid.add_child(_hud["feedback"])
	h.add_child(mid)
	var acc := VBoxContainer.new()
	acc.custom_minimum_size = Vector2(120, 0)
	acc.alignment = BoxContainer.ALIGNMENT_CENTER
	acc.add_theme_constant_override("separation", -6)
	_hud["acc"] = _label("-", "Big")
	_hud["acc"].horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	acc.add_child(_hud["acc"])
	var cap := _label("HITS", "Caption", 22)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	acc.add_child(cap)
	h.add_child(acc)
	for spec in [["streak", "NO MISTAKE"], ["points", "POINTS"], ["bonus", "BONUS"]]:
		var tile := VBoxContainer.new()
		tile.custom_minimum_size = Vector2(128, 0)
		tile.alignment = BoxContainer.ALIGNMENT_CENTER
		tile.add_theme_constant_override("separation", -6)
		_hud[spec[0]] = _label("0", "Big", 44)
		_hud[spec[0]].horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tile.add_child(_hud[spec[0]])
		var c := _label(spec[1], "Caption", 20)
		c.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tile.add_child(c)
		h.add_child(tile)
	for spec in [["Pause", "pause"], ["Restart", "restart"], ["Menu", "menu"]]:
		var b := _button(spec[0], spec[1])
		b.custom_minimum_size = Vector2(136, 0)
		h.add_child(b)
		_hud[spec[1]] = b


func update_hud(d: Dictionary) -> void:
	_hud["title"].text = d["title"]
	_hud["sub"].text = d["sub"]
	_hud["bar"].value = d["progress"]
	_hud["streak"].text = str(d["streak"])
	_hud["points"].text = str(d["points"])
	_hud["bonus"].text = "x%d" % d["mult"]
	_hud["bonus"].add_theme_color_override("font_color", ComboBoard.color(d["mult"]))
	_board.update_values(d["streak"], d["mult"], d["meter"], d["points"])
	_hud["acc"].text = d["acc"]
	_hud["feedback"].text = d["feedback"]
	_hud["feedback"].add_theme_color_override("font_color", d.get("feedback_color", MUTED))
	_hud["pause"].text = "Pause" if d["playing"] else "Resume"


# ---------------------------------------------------------------- results

class AccRing:
	extends Control
	var value := 0.0
	var font: Font
	var color := Color.WHITE

	func _notification(what: int) -> void:
		if what == NOTIFICATION_TRANSLATION_CHANGED:
			queue_redraw()

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0 - 16.0
		draw_arc(c, r, 0, TAU, 96, Color(1, 1, 1, 0.10), 22, true)
		if value > 0.0:
			draw_arc(c, r, -PI / 2.0, -PI / 2.0 + TAU * clampf(value / 100.0, 0.0, 1.0), 96, color, 22, true)
		var txt := "%d%%" % roundi(value)
		var fs := 76
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, c + Vector2(-w / 2.0, 22), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
		var sub := tr("hit")
		var w2 := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 28).x
		draw_string(font, c + Vector2(-w2 / 2.0, 62), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color(1, 1, 1, 0.6))


func _build_results() -> void:
	var p := _full_panel()
	_states["results"] = p
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 44)
	p.add_child(h)
	var ring := AccRing.new()
	ring.font = font_bold
	ring.custom_minimum_size = Vector2(380, 380)
	ring.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(ring)
	_res["ring"] = ring
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 14)
	h.add_child(v)
	_res["head"] = _label("Done!", "Logo")
	v.add_child(_res["head"])
	_res["song"] = _label("", "Muted")
	v.add_child(_res["song"])
	var tiles := HBoxContainer.new()
	tiles.add_theme_constant_override("separation", 12)
	for spec in [["hits", "HITS"], ["wrong", "WRONG"], ["missed", "MISSED"], ["streak", "NO MISTAKE"], ["points", "POINTS"]]:
		var tile := PanelContainer.new()
		tile.theme_type_variation = "Tile"
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tv := VBoxContainer.new()
		tv.add_theme_constant_override("separation", -4)
		var val := _label("0", "Big")
		tv.add_child(val)
		tv.add_child(_label(spec[1], "Caption", 22))
		tile.add_child(tv)
		tiles.add_child(tile)
		_res[spec[0]] = val
	v.add_child(tiles)
	_res["timing"] = _label("", "", 28)
	v.add_child(_res["timing"])
	_res["hardest"] = _label("", "", 28)
	v.add_child(_res["hardest"])
	var tip := PanelContainer.new()
	var tip_box := _box(Color(ACCENT, 0.10), 16, 18)
	tip_box.border_color = ACCENT
	tip_box.border_width_left = 6
	tip.add_theme_stylebox_override("panel", tip_box)
	tip.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_res["tip"] = _label("", "", 30)
	_res["tip"].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.add_child(_res["tip"])
	v.add_child(tip)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 12)
	var again := _button("Restart", "restart", null, "Primary")
	again.add_theme_font_size_override("font_size", 36)
	again.custom_minimum_size = Vector2(300, 76)
	btns.add_child(again)
	for spec in [["Next song", "next"], ["Menu", "menu"]]:
		var b := _button(spec[0], spec[1])
		b.custom_minimum_size = Vector2(240, 76)
		btns.add_child(b)
	v.add_child(btns)


func show_results(s: Dictionary) -> void:
	var acc: float = s.get("acc", 0.0)
	var ring: AccRing = _res["ring"]
	ring.value = acc
	ring.color = ACCENT if acc >= 90.0 else (AMBER if acc >= 70.0 else BAD)
	ring.queue_redraw()
	_res["head"].text = "Beautiful!" if acc >= 95.0 else ("Well done!" if acc >= 80.0 else "Done, keep practising")
	var mode := tr("wait mode") if s.get("wait", false) else tr("play along")
	var hand: int = s.get("hand", -1)
	_res["song"].text = tr("%s  ·  %s  ·  tempo %d%%  ·  %s") % [s.get("title", ""), mode, roundi(s.get("speed", 1.0) * 100),
		{-1: tr("both hands"), 0: tr("left hand"), 1: tr("right hand")}[hand]]
	_res["hits"].text = "%d/%d" % [s.get("hits", 0), s.get("total", 0)]
	_res["wrong"].text = str(s.get("wrong", 0))
	_res["missed"].text = str(s.get("missed", 0))
	_res["streak"].text = str(s.get("streak", 0))
	_res["points"].text = str(s.get("points", 0))
	_res["points"].get_parent().get_parent().visible = _board.parts["points"]
	var timing: String = s.get("timing", "")
	_res["timing"].text = "Timing: " + timing if timing != "" else "Timing: not measured in wait mode"
	var hardest: String = s.get("hardest", "")
	_res["hardest"].text = tr("Hardest passage: %s") % hardest if hardest != "" else "No difficult passages: 85% or better throughout"
	var tips: Array = s.get("tips", [])
	_res["tip"].text = tips[0] if not tips.is_empty() else "Play it again and see if your streak gets longer."


# ---------------------------------------------------------------- calibration

var _follow_btn: Button
var _wifi_btn: Button
var _password: LineEdit
var _key_rows: VBoxContainer
var _setup_status: Label
var _setup_ok: Button

signal password_entered(password: String)


func _build_calib() -> void:
	var p := _full_panel()
	_states["calib"] = p
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	p.add_child(v)
	_cal["title"] = _label("Calibrate", "Logo")
	v.add_child(_cal["title"])
	_cal["steps"] = _label("", "", 32)
	_cal["steps"].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_cal["steps"])
	_cal["dots"] = _label("", "Big")
	v.add_child(_cal["dots"])
	_cal["bar"] = ProgressBar.new()
	_cal["bar"].max_value = 1.0
	_cal["bar"].step = 0.0
	_cal["bar"].show_percentage = false
	_cal["bar"].custom_minimum_size = Vector2(0, 26)
	_cal["bar"].visible = false
	v.add_child(_cal["bar"])
	_cal["status"] = _label("", "", 30)
	_cal["status"].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cal["status"].size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_cal["status"])
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 10)
	for spec in [["Panel up", "screen_up"], ["Panel down", "screen_down"], ["Tilt more", "tilt_more"], ["Tilt less", "tilt_less"]]:
		var sb := _button(spec[0], spec[1])
		sb.custom_minimum_size = Vector2(250, 64)
		srow.add_child(sb)
	_cal["screen_row"] = srow
	v.add_child(srow)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 12)
	_cal["done"] = _button("Done", "calib_done", null, "Primary")
	_cal["done"].custom_minimum_size = Vector2(320, 84)
	_cal["done"].add_theme_font_size_override("font_size", 38)
	btns.add_child(_cal["done"])
	_cal["cameras"] = _button("Use the cameras", "follow")
	_cal["cameras"].custom_minimum_size = Vector2(420, 84)
	btns.add_child(_cal["cameras"])
	_cal["cancel"] = _button("Cancel", "calib_cancel")
	_cal["cancel"].custom_minimum_size = Vector2(260, 84)
	btns.add_child(_cal["cancel"])
	v.add_child(btns)


## n = number of points, ok = fit is good enough to save.
func set_calib(title: String, steps: String, status: String, n: int, ok: bool, show_cancel := true, show_screen := false, other_way := "", show_done := true) -> void:
	_cal["bar"].visible = false
	_cal["bar"].value = 0.0
	_cal["status"].add_theme_font_size_override("font_size", 30)
	_cal["cameras"].visible = other_way != ""
	_cal["cameras"].text = other_way
	_cal["done"].visible = show_done
	_cal["title"].text = title
	_cal["steps"].text = steps
	_cal["status"].text = status
	_cal["status"].add_theme_color_override("font_color", ACCENT if ok else TEXT)
	var dots := ""
	if n >= 0:
		dots = tr("%d %s measured") % [n, tr("point") if n == 1 else tr("points")]
		if ok:
			dots += tr("  -  fits")
	_cal["dots"].text = dots
	_cal["dots"].add_theme_color_override("font_color", ACCENT if ok else AMBER)
	_cal["cancel"].visible = show_cancel
	_cal["screen_row"].visible = show_screen


## While the cameras look for the piano. `waits`: it depends on the player.
func set_calib_progress(value: float, text: String, waits: bool, delta: float) -> void:
	var bar: ProgressBar = _cal["bar"]
	bar.visible = true
	bar.value = lerpf(bar.value, value, 1.0 - exp(-5.0 * delta))
	_cal["status"].text = text
	_cal["status"].add_theme_font_size_override("font_size", 40)
	_cal["status"].add_theme_color_override("font_color", AMBER if waits else ACCENT)


# ---------------------------------------------------------------- diagnostics

var _step := {}


## A page with a question and big buttons, for the steps after the start.
func _build_step() -> void:
	var p := _full_panel()
	_states["step"] = p
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 24)
	p.add_child(v)
	_step["title"] = _label("", "Logo")
	v.add_child(_step["title"])
	_step["text"] = _label("", "", 36)
	_step["text"].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_step["text"].size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_step["text"])
	_step["row"] = HBoxContainer.new()
	_step["row"].add_theme_constant_override("separation", 12)
	v.add_child(_step["row"])


## `buttons`: [[text, id, arg], ...]; the first one is the usual answer.
func show_step(title: String, text: String, buttons: Array) -> void:
	_step["title"].text = title
	_step["text"].text = text
	for b in _step["row"].get_children():
		_step["row"].remove_child(b)
		b.queue_free()
	for i in buttons.size():
		var b := _button(buttons[i][0], buttons[i][1], buttons[i][2] if buttons[i].size() > 2 else null, "Primary" if i == 0 else "")
		b.custom_minimum_size = Vector2(0, 100)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_step["row"].add_child(b)
	show_state("step")


## The one-time set-up of the camera add-on: a password field with its own keys,
## because there is no other keyboard in the headset.
func _build_setup() -> void:
	var p := _full_panel()
	_states["setup"] = p
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	v.add_child(_label("Follow the piano", "Logo"))
	var text := _label("KeySight can use the headset's cameras to keep the keys in place. The system has to allow this once, with your password (the one from desktop mode). KeySight doesn't store it. The pictures never leave the headset, and the add-on only runs while KeySight does.", "", 24)
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(text)
	_password = LineEdit.new()
	_password.secret = true
	_password.context_menu_enabled = false
	_password.placeholder_text = "Password"
	_password.custom_minimum_size = Vector2(0, 56)
	_password.add_theme_font_size_override("font_size", 30)
	for style: String in ["normal", "focus"]:
		var field := StyleBoxFlat.new()
		field.bg_color = Color(0.13, 0.135, 0.15)
		field.set_corner_radius_all(14)
		field.set_border_width_all(2)
		field.border_color = ACCENT if style == "focus" else Color(1, 1, 1, 0.12)
		field.draw_center = style == "normal"   # the focus style is drawn on top
		field.content_margin_left = 24
		field.content_margin_right = 24
		_password.add_theme_stylebox_override(style, field)
	_password.text_submitted.connect(func(_t: String) -> void: _send_password())
	v.add_child(_password)
	_key_rows = VBoxContainer.new()
	_key_rows.add_theme_constant_override("separation", 6)
	v.add_child(_key_rows)
	_show_keys("lower")
	_setup_status = _label("", "", 24)
	v.add_child(_setup_status)
	_setup_ok = _button("Allow", "", null, "Primary")
	_setup_ok.pressed.connect(_send_password)
	v.add_child(_buttons([_setup_ok, _button("Cancel", "setup_cancel")]))


const KEY_SETS := {
	"lower": ["1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm"],
	"upper": ["1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"],
	"signs": ["!\"#$%&'()*", "+,-./:;<=>", "?@[\\]^_`{|}~", "äöüßÄÖÜ€§°"],
}


func _show_keys(which: String) -> void:
	for r in _key_rows.get_children():
		_key_rows.remove_child(r)
		r.queue_free()
	for line: String in KEY_SETS[which]:
		var row := []
		for c in line:
			row.append(_plain_key(c, func() -> void: _password.insert_text_at_caret(c)))
		_key_rows.add_child(_stretch(_buttons(row), 50, 26))
	var extra := []
	for e: Array in [["abc", "lower"], ["ABC", "upper"], ["#+=", "signs"]]:
		extra.append(_plain_key(e[0], _show_keys.bind(e[1]), true))
	extra.append(_plain_key("␣", func() -> void: _password.insert_text_at_caret(" ")))
	extra.append(_plain_key("⌫", func() -> void: _password.text = _password.text.left(-1); _password.caret_column = 999))
	_key_rows.add_child(_stretch(_buttons(extra), 50, 26))


func _plain_key(text: String, action: Callable, later := false) -> Button:
	var b := Button.new()
	b.text = text
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action, CONNECT_DEFERRED if later else 0)
	return b


func _send_password() -> void:
	if _password.text == "" or _setup_ok.disabled:
		return
	var typed := _password.text
	_password.clear()
	password_entered.emit(typed)


func show_setup(status: String, busy := false) -> void:
	_password.clear()
	_setup_status.text = status
	_setup_ok.disabled = busy
	show_state("setup")
	_password.grab_focus()


func _build_diag() -> void:
	var p := _full_panel()
	_states["diag"] = p
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	p.add_child(v)
	v.add_child(_label("Diagnostics", "H2"))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(scroll)
	_diag_label = _label("", "", 24)
	scroll.add_child(_diag_label)
	_camera_view = TextureRect.new()
	_camera_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_camera_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_camera_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_camera_view.visible = false
	v.add_child(_camera_view)
	_diag_scroll = scroll
	_camera_btn = _button("Camera picture", "camera_picture")
	var row := _buttons([_button("Back", "back"), _camera_btn, _button("Set up piano", "device_edit")])
	row.custom_minimum_size = Vector2(1000, 0)
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(row)


var _camera_view: TextureRect
var _camera_btn: Button
var _diag_scroll: ScrollContainer


## What the cameras see, with the keys drawn into it; null = back to the text.
func set_camera_picture(img: Image) -> void:
	_camera_view.visible = img != null
	_diag_scroll.visible = img == null
	_camera_view.texture = ImageTexture.create_from_image(img) if img else null


func set_diag(text: String) -> void:
	_diag_label.text = text


# ---------------------------------------------------------------- states

func set_score_enabled(on: bool) -> void:
	score_enabled = on
	score.visible = _state == "lesson" and on
	_show_parts()


## Without sheet music there is room for the big display, otherwise the same
## numbers are in the lesson bar.
func _show_parts() -> void:
	if _board == null:
		return
	_board.visible = _state == "lesson" and not score_enabled
	for k: String in _board.parts:
		_hud[k].get_parent().visible = score_enabled and _board.parts[k]


func show_state(name: String) -> void:
	_state = name
	score.visible = name == "lesson" and score_enabled
	_show_parts()
	for k in _states.keys():
		_states[k].visible = k == name
