class_name ComboBoard
extends Control
## The big display above the falling notes: notes in a row without a mistake,
## points and the bonus meter. Each part can be switched off.

var font: Font
var parts := {"streak": true, "points": true, "bonus": true}
var _streak := 0
var _mult := 1
var _meter := 0.0
var _points := 0
var _shown_points := 0.0
var _shown_meter := 0.0
var _pop := 0.0        # 1 -> 0 after a hit
var _shock := 0.0      # 1 -> 0 after a mistake


func _init(f: Font) -> void:
	font = f
	mouse_filter = Control.MOUSE_FILTER_IGNORE


static func color(mult: int) -> Color:
	var pair: Array = NoteHighway.PALETTES[NoteHighway.palette]
	return {1: AppUI.TEXT, 2: pair[0], 4: pair[1]}.get(mult, AppUI.AMBER)


func update_values(streak: int, mult: int, meter: float, points: int) -> void:
	if streak > _streak:
		_pop = 1.0
	elif streak < _streak:
		_shock = 1.0 if points > 0 else 0.0
	_streak = streak
	_mult = mult
	_meter = meter
	_points = points
	if points < _shown_points:
		_shown_points = points
	queue_redraw()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var moving := _pop > 0.0 or _shock > 0.0 or absf(_shown_points - _points) > 0.5 or absf(_shown_meter - _meter) > 0.002
	_pop = maxf(0.0, _pop - delta * 5.0)
	_shock = maxf(0.0, _shock - delta * 2.0)
	_shown_points = lerpf(_shown_points, _points, minf(1.0, delta * 10.0))
	if absf(_shown_points - _points) < 1.0:
		_shown_points = _points
	_shown_meter = lerpf(_shown_meter, _meter, minf(1.0, delta * 12.0))
	if moving:
		queue_redraw()


func _text(at: Vector2, text: String, font_size: int, col: Color, outline := true) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var p := at + Vector2(-w / 2.0, font_size * 0.35)
	if outline:   # readable in passthrough
		draw_string_outline(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 14, Color(0.05, 0.06, 0.09, 0.8))
	draw_string(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)


func _draw() -> void:
	var y := size.y * 0.45
	var col := color(_mult)
	if parts["streak"]:
		var shake := Vector2(sin(_shock * 40.0) * 18.0 * _shock, 0)
		_text(Vector2(size.x / 2.0, y) + shake, str(_streak), int(230 * (1.0 + 0.16 * _pop)), col.lerp(AppUI.BAD, _shock))
		_text(Vector2(size.x / 2.0, y + 160), tr("notes without a mistake"), 38, AppUI.TEXT)
	if parts["points"]:
		_text(Vector2(size.x * 0.17, y), _grouped(roundi(_shown_points)), 104, AppUI.TEXT)
		_text(Vector2(size.x * 0.17, y + 160), tr("points"), 38, AppUI.TEXT)
	if parts["bonus"]:
		var c := Vector2(size.x * 0.83, y)
		draw_arc(c, 112, 0, TAU, 72, Color(0.05, 0.06, 0.09, 0.7), 34, true)
		draw_arc(c, 112, 0, TAU, 72, Color(1, 1, 1, 0.14), 22, true)
		var full := 1.0 if _mult >= PracticeSession.MAX_MULT else _shown_meter
		if full > 0.01:
			draw_arc(c, 112, -PI / 2.0, -PI / 2.0 + TAU * full, 72, col.lerp(AppUI.BAD, _shock), 22, true)
		_text(c, "x%d" % _mult, int(104 * (1.0 + 0.08 * _pop)), col)
		_text(c + Vector2(0, 160), tr("bonus"), 38, AppUI.TEXT)


static func _grouped(n: int) -> String:
	var s := str(n)
	var out := ""
	while s.length() > 3:
		out = " " + s.right(3) + out
		s = s.left(-3)
	return s + out
