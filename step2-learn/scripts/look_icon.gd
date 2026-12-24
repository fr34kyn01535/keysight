class_name LookIcon
extends Control
## Small drawings for the "Look" tab: a picture says more than "Falling".

var kind := ""      # "view", "style" or "palette"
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
