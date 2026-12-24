class_name LookIcon
extends Control
## Small drawings for the "Look" tab: a picture says more than "Falling".

var kind := ""      # "view", "style", "palette", "mod" or "game"
var index := 0

const INK := Color(0.92, 0.94, 0.98)
const PLATE := Color(0.05, 0.06, 0.09)


func _init(k: String, i: int) -> void:
	kind = k
	index = i
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var plate := StyleBoxFlat.new()
	plate.bg_color = PLATE
	plate.set_corner_radius_all(8)
	draw_style_box(plate, Rect2(Vector2.ZERO, size))
	match kind:
		"view": _draw_view()
		"style": _draw_note(Rect2(size.x * 0.2, size.y * 0.24, size.x * 0.6, size.y * 0.52), NoteHighway.PALETTES[NoteHighway.palette][1], index)
		"palette": _draw_palette()
		"mod": _draw_modifier()
		"game": _draw_game()


func _keys(y: float, h: float, lit := -1) -> void:
	var w := (size.x - 24.0) / 7.0
	for i in 7:
		draw_rect(Rect2(12 + i * w, y, w - 2, h), AppUI.AMBER if i == lit else Color(INK, 0.8))


## A circular arrow around `c`.
func _arrow(c: Vector2, r: float, from: float, to: float, col: Color) -> void:
	draw_arc(c, r, from, to, 40, col, 6.0, true)
	var tip := c + Vector2.from_angle(to) * r
	var along := Vector2.from_angle(to + PI / 2.0)
	var out := Vector2.from_angle(to)
	draw_colored_polygon([tip + along * 15.0, tip + out * 12.0, tip - out * 12.0], col)


func _draw_game() -> void:
	var pair: Array = NoteHighway.PALETTES[NoteHighway.palette]
	var w := size.x
	var h := size.y
	if index == 0:   # falling notes, sparks and a bonus
		for n: Array in [[0.16, 0.05, 0.4, 0], [0.30, 0.3, 0.55, 0], [0.48, 0.1, 0.35, 1]]:
			draw_rect(Rect2(w * n[0], h * n[1], w * 0.08, h * n[2]), pair[n[3]])
		var hit := Vector2(w * 0.34, h * 0.86)
		for i in 9:
			var dir := Vector2.from_angle(-PI * (0.08 + i * 0.105))
			draw_line(hit + dir * 9.0, hit + dir * (17.0 + 7.0 * (i % 2)), AppUI.AMBER, 3.0, true)
		draw_string(ThemeDB.fallback_font if get_theme_default_font() == null else get_theme_default_font(), Vector2(w * 0.66, h * 0.66), "x8", HORIZONTAL_ALIGNMENT_LEFT, -1, 44, AppUI.AMBER)
	else:            # a line of music
		var gap := (h - 26.0) / 4.0
		for i in 5:
			draw_line(Vector2(12, 13 + i * gap), Vector2(w - 12, 13 + i * gap), Color(INK, 0.55), 1.5)
		for n: Array in [[0.18, 3.0], [0.34, 2.0], [0.5, 1.5], [0.62, 2.5], [0.82, 3.5]]:
			var p := Vector2(w * n[0], 13 + n[1] * gap)
			draw_circle(p, 5.5, INK)
			draw_line(p + Vector2(4.5, 0), p + Vector2(4.5, -gap * 2.0), INK, 2.0)


func _draw_modifier() -> void:
	var c := size / 2.0
	var pair: Array = NoteHighway.PALETTES[NoteHighway.palette]
	match index:
		0:   # one hand plays (key pressed), a loudspeaker sounds the other
			_keys(size.y - 28, 20, 5)
			var s := Vector2(size.x * 0.36, size.y * 0.36)
			draw_colored_polygon([s + Vector2(-22, -8), s + Vector2(-10, -8), s + Vector2(4, -20), s + Vector2(4, 20), s + Vector2(-10, 8), s + Vector2(-22, 8)], pair[0])
			for r: float in [14.0, 25.0, 36.0]:
				draw_arc(s + Vector2(4, 0), r, -0.75, 0.75, 20, pair[0], 4.0, true)
		1:   # a falling note that fades away
			for i in 5:
				draw_rect(Rect2(c.x - 13, 8 + i * 13, 26, 11), Color(pair[1], 1.0 - i * 0.22))
			_keys(size.y - 20, 13)
		2:   # a lit key, crossed out
			_keys(size.y * 0.3, size.y * 0.5, 3)
			draw_line(Vector2(size.x * 0.2, size.y * 0.88), Vector2(size.x * 0.8, size.y * 0.14), PLATE, 14.0, true)
			draw_line(Vector2(size.x * 0.2, size.y * 0.88), Vector2(size.x * 0.8, size.y * 0.14), AppUI.BAD, 6.0, true)
		3:   # wrong: back to the start
			_arrow(c, 33.0, PI * 1.35, -PI * 0.35, AppUI.BAD)
			for d: float in [-1.0, 1.0]:
				draw_line(c + Vector2(-11, -11 * d), c + Vector2(11, 11 * d), AppUI.BAD, 7.0, true)
		4:   # round and round
			_arrow(c, 31.0, PI * 1.1, PI * 1.85, INK)
			_arrow(c, 31.0, PI * 0.1, PI * 0.85, INK)
		5:   # notes with a finger number
			var font := get_theme_default_font()
			for n: Array in [[0.24, 0.30, "1"], [0.5, 0.16, "2"], [0.76, 0.02, "3"]]:
				var r := Rect2(size.x * n[0] - 14, size.y * n[1] + 5, 28, size.y * 0.58)
				draw_rect(r, pair[1])
				draw_string_outline(font, Vector2(r.position.x, r.end.y - 6), n[2], HORIZONTAL_ALIGNMENT_CENTER, 28, 30, 8, PLATE)
				draw_string(font, Vector2(r.position.x, r.end.y - 6), n[2], HORIZONTAL_ALIGNMENT_CENTER, 28, 30, Color.WHITE)


func _draw_view() -> void:
	var w := size.x
	var h := size.y
	var top := 6.0
	if index != 0:   # staff
		var gap := (h - 30.0) / 4.0 if index == 1 else 4.5
		for i in 5:
			draw_line(Vector2(8, top + 5 + i * gap), Vector2(w - 8, top + 5 + i * gap), Color(INK, 0.55), 1.5)
		for n: Vector2 in [Vector2(0.25, 3.0), Vector2(0.45, 2.0), Vector2(0.65, 1.0), Vector2(0.82, 2.5)]:
			var p := Vector2(w * n.x, top + 5 + n.y * gap)
			draw_circle(p, 4.0 if index == 1 else 3.0, INK)
			draw_line(p + Vector2(3, 0), p + Vector2(3, -gap * 2.0), INK, 1.5)
	if index != 1:   # falling notes
		var y0 := top if index == 0 else h * 0.48
		var room := h - 14.0 - y0
		for n: Array in [[0.18, 0.45, 0.5, 0], [0.38, 0.0, 0.45, 0], [0.56, 0.3, 0.6, 1], [0.76, 0.05, 0.4, 1]]:
			draw_rect(Rect2(w * n[0], y0 + room * n[1], w * 0.09, room * n[2]), NoteHighway.PALETTES[NoteHighway.palette][n[3]])
	# keys
	for i in 8:
		draw_rect(Rect2(6 + i * (w - 12) / 8.0, h - 12, (w - 12) / 8.0 - 1.5, 8), Color(INK, 0.8))


func _draw_palette() -> void:
	var r := Rect2(6, 6, size.x - 12, size.y - 12)
	if index == NoteHighway.RAINBOW:
		for i in 12:
			draw_rect(Rect2(r.position.x + r.size.x * i / 12.0, r.position.y, r.size.x / 12.0 + 0.5, r.size.y), NoteHighway.rainbow(i))
		return
	var pair: Array = NoteHighway.PALETTES[index]
	draw_rect(Rect2(r.position, Vector2(r.size.x / 2.0 - 1, r.size.y)), pair[0])
	draw_rect(Rect2(r.position + Vector2(r.size.x / 2.0 + 1, 0), Vector2(r.size.x / 2.0 - 1, r.size.y)), pair[1])


func _draw_note(r: Rect2, col: Color, style: int) -> void:
	var b := StyleBoxFlat.new()
	b.set_corner_radius_all(6 if style != NoteHighway.STYLE_SOLID else 3)
	b.bg_color = col
	match style:
		NoteHighway.STYLE_NEON:
			b.bg_color = col.darkened(0.15)
			b.set_border_width_all(2)
			b.border_color = col.lightened(0.5)
			b.shadow_color = Color(col, 0.45)
			b.shadow_size = 7
		NoteHighway.STYLE_OUTLINE:
			b.bg_color = Color(col, 0.08)
			b.set_border_width_all(3)
			b.border_color = col
		NoteHighway.STYLE_GLASS:
			b.bg_color = Color(col, 0.35)
			b.set_border_width_all(1)
			b.border_color = Color(1, 1, 1, 0.5)
	draw_style_box(b, r)
	if style == NoteHighway.STYLE_GLASS:
		draw_rect(Rect2(r.position + Vector2(5, 4), Vector2(r.size.x - 10, r.size.y * 0.28)), Color(1, 1, 1, 0.35))
