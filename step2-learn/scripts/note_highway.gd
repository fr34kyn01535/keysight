class_name NoteHighway
extends Node3D
## Falling notes (like Synthesia), as a child of the PianoKeyboard.
##
## The notes fall in a vertical plane on the back edge of the keys.
## The bottom of a bar touches the key exactly when you have to
## press it; the length of the bar is the duration of the note.
## Idea and colours per hand from piARno (MIT), code newly written.

const FALL_SPEED := 0.22      # metres per second of song time
const MAX_HEIGHT := 0.45      # default height of the highway
const SHORT_HEIGHT := 0.26    # shorter when the score is shown too

## Height of the highway (lookahead = max_height / FALL_SPEED).
var max_height := MAX_HEIGHT:
	set(v):
		max_height = v
		if _guides:
			_guides.scale = Vector3(1, v / MAX_HEIGHT, 1)
const BAR_DEPTH := 0.006
const HINT_LEAD := 1.0        # seconds before the note that the key starts to light up

## Colours: [left hand, right hand]. The last one colours by note name instead.
const PALETTES := [
	[Color(0.22, 0.86, 1.0), Color(0.74, 0.40, 1.0)],    # cyan and violet (like the artwork)
	[Color(0.25, 0.55, 1.0), Color(1.0, 0.50, 0.12)],    # ice and fire
	[Color(0.35, 0.95, 0.75), Color(1.0, 0.42, 0.70)],   # mint and pink
	[Color(0.95, 0.25, 0.25), Color(1.0, 0.82, 0.30)],   # Christmas: red and gold
	[Color(0.62, 0.70, 0.82), Color(1.0, 1.0, 1.0)],     # silver and white
	[Color(0.22, 0.86, 1.0), Color(0.74, 0.40, 1.0)],    # rainbow (the pair is for the menu and the score)
]
const RAINBOW := 5
enum { STYLE_NEON, STYLE_SOLID, STYLE_OUTLINE, STYLE_GLASS }
const MAX_SPARKS := 240

static var palette := 0
var style := STYLE_NEON:
	set(v):
		style = v
		if _mat:
			_mat.set_shader_parameter("style", v)
var glow := true:
	set(v):
		glow = v
		if _mat:
			_mat.set_shader_parameter("glow_amount", 1.0 if v else 0.0)
var beams := true          # light beam above keys that are due
var sparks := true         # a shower of sparks for a note that is hit
var _sparks: Array = []    # [position, speed, age, life, colour, size]
var _mat: ShaderMaterial
const COLOR_HIT := Color(0.25, 0.95, 0.35)
const COLOR_MISS := Color(0.45, 0.45, 0.45)

enum { PENDING, HIT, MISSED, OTHER_HAND }

var keyboard: PianoKeyboard
var notes: Array[Dictionary] = []
var fading := false       # modifier: notes disappear before they reach the keys
var show_next := true     # a frame around the keys to press next
var bonus := 1            # from 2 on sparks trickle down on the next keys, more with every step
const TRICKLE := {2: 10.0, 4: 18.0, 8: 30.0}   # sparks per second and key
var _next: Array = []     # [pitch, hand, height of the note above the key]
var practice_hand := -1   # -1 both, 0 left, 1 right

var _mm: MultiMesh
var _mmi: MultiMeshInstance3D
var _plane_z := 0.0
var _base_y := 0.0
var _max_instances := 900
var _guides: MultiMeshInstance3D


func _init(kb: PianoKeyboard) -> void:
	keyboard = kb


func _ready() -> void:
	_plane_z = -PianoKeyboard.WHITE_LENGTH + 0.004
	_base_y = PianoKeyboard.WHITE_HEIGHT + PianoKeyboard.BLACK_HEIGHT
	# Glowing, rounded tiles + light beams (shaders/note.gdshader).
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/note.gdshader")
	mat.render_priority = 2
	_mat = mat
	style = style
	glow = glow
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = mat
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	_mm.mesh = quad
	_mm.instance_count = _max_instances
	_mm.visible_instance_count = 0
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = _mm
	_mmi.custom_aabb = AABB(Vector3(-1, -0.1, -0.5), Vector3(2, 1.2, 1))
	add_child(_mmi)
	_build_guides()


## Thin vertical lines at every C and F, so you can follow the lanes.
func _build_guides() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1, 1, 1, 0.035)
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	box.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = box
	var xs: Array[float] = []
	for n in range(PianoKeyboard.lowest, PianoKeyboard.highest + 1):
		if n % 12 == 0 or n % 12 == 5:
			# seam to the left of C and F
			xs.append(PianoKeyboard.key_center_x(n) - PianoKeyboard.WHITE_WIDTH / 2.0 - keyboard.total_width / 2.0)
	mm.instance_count = xs.size()
	for i in xs.size():
		var t := Transform3D(Basis.from_scale(Vector3(0.002, MAX_HEIGHT, 0.0005)),
			Vector3(xs[i], _base_y + MAX_HEIGHT / 2.0, _plane_z - 0.004))
		mm.set_instance_transform(i, t)
	_guides = MultiMeshInstance3D.new()
	_guides.multimesh = mm
	_guides.scale = Vector3(1, max_height / MAX_HEIGHT, 1)
	add_child(_guides)


## The keyboard has another number of keys now.
func keys_changed() -> void:
	_guides.free()
	_build_guides()


func set_notes(n: Array[Dictionary]) -> void:
	notes = n


static func rainbow(pitch: int) -> Color:
	return Color.from_hsv(posmod(pitch * 7, 12) / 12.0, 0.72, 1.0)   # a fifth apart = next to each other


## Sparks at a key; the harder you play, the more there are and the higher they fly.
func burst(pitch: int, hand: int, velocity: int, boost := 1.0) -> void:
	if not sparks:
		return
	var force := clampf(velocity / 127.0, 0.1, 1.0)
	var at := Vector3(keyboard.local_x(pitch), _base_y + 0.004, _plane_z + 0.006)
	var col := hand_color(hand, false, pitch).lightened(0.25)
	for i in int((6 + 16 * force) * boost):
		if _sparks.size() >= MAX_SPARKS:
			_sparks.pop_front()
		var speed := Vector3(randf_range(-0.10, 0.10), (randf_range(0.12, 0.30) + 0.35 * force * randf()) * sqrt(boost), randf_range(-0.02, 0.05))
		_sparks.append([at, speed, 0.0, randf_range(0.35, 0.8), col, randf_range(0.005, 0.012)])


## Sparks along the whole keyboard, for a milestone.
func celebrate() -> void:
	for i in 24:
		burst(24 + i * 3 + randi_range(0, 2), i % 2, 110, 0.45)


## Fine sparks that fall from the note, or from just above a key that is due, onto the key.
func _trickle(delta: float) -> void:
	if not sparks or not TRICKLE.has(bonus):
		return
	for k: Array in _next:
		if randf() > TRICKLE[bonus] * delta:
			continue
		var from := maxf(k[2], 0.05)
		var fall := randf_range(0.10, 0.18)
		var width := PianoKeyboard.key_width(k[0])
		var at := Vector3(keyboard.local_x(k[0]) + randf_range(-0.4, 0.4) * width, _base_y + from, _plane_z + randf_range(0.004, 0.02))
		# They are gone when they reach the key: from = fall * life + 0.35 * life^2 (see _process)
		var life := (sqrt(fall * fall + 1.4 * from) - fall) / 0.7
		if _sparks.size() >= MAX_SPARKS:
			_sparks.pop_front()
		_sparks.append([at, Vector3(randf_range(-0.01, 0.01), -fall, randf_range(0.0, 0.03)), 0.0, life,
			hand_color(k[1], false, k[0]).lerp(Color(1.0, 0.92, 0.7), 0.6), randf_range(0.0045, 0.008)])


func _process(delta: float) -> void:
	_trickle(delta)
	for i in range(_sparks.size() - 1, -1, -1):
		var s: Array = _sparks[i]
		s[2] += delta
		if s[2] >= s[3]:
			_sparks.remove_at(i)
			continue
		s[1].y -= 0.7 * delta
		s[0] += s[1] * delta


static func hand_color(hand: int, black: bool, pitch := -1) -> Color:
	var c: Color = PALETTES[palette][hand]
	if palette == RAINBOW and pitch >= 0:
		c = rainbow(pitch)
	if black:
		c = c.darkened(0.25)
	return c


## Modifier "Fading notes": visible in the upper part, gone in the lowest third.
static func fade_alpha(height: float) -> float:
	return clampf((height - 0.35) / 0.25, 0.0, 1.0)


## The notes to press next: those of the first chord that is still open.
func next_notes(t: float, cursor: int, until: float) -> Array:
	var out := []
	for i in range(cursor, notes.size()):
		var n: Dictionary = notes[i]
		if n["start"] > until or not out.is_empty() and n["start"] > out[0]["start"] + PracticeSession.CHORD_WINDOW:
			break
		if n["state"] == PENDING and n["start"] > t - 0.25:
			out.append(n)
	return out


## Lying on a key: [x, z of the middle, width, length]. Of a white key the wide part in front.
func key_face(pitch: int) -> Array:
	if PianoKeyboard.is_black(pitch):
		return [keyboard.local_x(pitch), -(PianoKeyboard.WHITE_LENGTH - PianoKeyboard.BLACK_LENGTH / 2.0), PianoKeyboard.BLACK_WIDTH - 0.002, PianoKeyboard.BLACK_LENGTH - 0.002]
	var front := PianoKeyboard.WHITE_LENGTH - PianoKeyboard.BLACK_LENGTH - 0.0015
	return [keyboard.local_x(pitch), -front / 2.0, PianoKeyboard.WHITE_WIDTH - 0.003, front - 0.002]


## Draws all notes around song time `t` and returns the key hints:
## { note: [colour, strength] }.
func update_view(t: float, cursor: int) -> Dictionary:
	var hints := {}
	var lookahead := max_height / FALL_SPEED
	var count := 0
	var beam_items: Array = []
	var tiles: Array = []
	var bursts: Array = []
	var i := cursor
	while i < notes.size():
		var n: Dictionary = notes[i]
		var start: float = n["start"]
		if start > t + lookahead:
			break
		i += 1
		var end: float = n["end"]
		if end < t:
			continue
		var pitch: int = n["pitch"]
		var black := PianoKeyboard.is_black(pitch)
		var state: int = n["state"]
		var col := hand_color(n["hand"], black, pitch)
		var alpha := 0.85
		if state == OTHER_HAND:
			alpha = 0.22
		elif state == HIT:
			col = col.lerp(COLOR_HIT, 0.55)
		elif state == MISSED:
			col = COLOR_MISS
			alpha = 0.5
		# Hint on the key: lights up in the second before the note.
		if state != OTHER_HAND:
			var s := 0.0
			if start > t:
				s = 1.0 - (start - t) / HINT_LEAD
			elif state == PENDING:
				s = 1.0
			if s > 0.0 and (not hints.has(pitch) or hints[pitch][1] < s):
				hints[pitch] = [hand_color(n["hand"], false, pitch), s]
		var bottom := maxf(0.0, (start - t) * FALL_SPEED)
		var top := minf(max_height, (end - t) * FALL_SPEED)
		if top <= bottom:
			continue
		if fading and state != OTHER_HAND:
			var fade := fade_alpha(bottom / max_height)
			alpha *= fade
			if fade <= 0.0:
				continue
		var w := PianoKeyboard.key_width(pitch) - 0.003
		var x := keyboard.local_x(pitch)
		var z := _plane_z + (0.002 if black else 0.0)
		var h := top - bottom
		var y0 := _base_y
		# Light beam: up from the key, for notes that are close or sounding.
		if beams and state != OTHER_HAND and not fading and start - t < 1.2:
			var s_beam := clampf(1.0 - (start - t) / 1.2, 0.0, 1.0)
			beam_items.append([x, y0, z - 0.002, w * 1.6, max_height, col, 1.0, s_beam])
		tiles.append([x, y0 + bottom, z, w, h, col, alpha])
		# Glow where the bar touches the key.
		if start <= t and state != OTHER_HAND:
			var since := t - start
			var puff := 1.0 + 0.8 * maxf(0.0, 1.0 - since / 0.18)
			bursts.append([x, y0 + 0.004, z + 0.004, w * 3.2 * puff, 0.030 * puff, col.lightened(0.3), 1.0, 0.9])
	var marks: Array = []
	_next.clear()
	if show_next:
		for n: Dictionary in next_notes(t, cursor, t + lookahead):
			var pitch: int = n["pitch"]
			var near := clampf(1.0 - (n["start"] - t) / lookahead, 0.0, 1.0)
			var col := hand_color(n["hand"], false, pitch)
			for other: int in hints:             # what comes after it steps back
				if hints[other].size() < 3:
					hints[other][1] = minf(hints[other][1], 0.45)
			hints[pitch] = [col.lightened(0.2), 0.75 + 0.25 * near, true]
			var face := key_face(pitch)
			var y := PianoKeyboard.key_top_y(pitch) + 0.0015
			marks.append([face[0], y, face[1], face[2], face[3], col, 1.0, 0.6 + 0.4 * near, 3.0])
			_next.append([pitch, n["hand"], maxf(0.0, n["start"] - t) * FALL_SPEED])
	for s in _sparks:
		var left: float = 1.0 - s[2] / s[3]
		bursts.append([s[0].x, s[0].y, s[0].z, s[5], s[5], s[4], 1.0, left])
	for item in beam_items + tiles + marks + bursts:
		if count >= _max_instances:
			break
		_put(count, item)
		count += 1
	_mm.visible_instance_count = count
	return hints


## item = [x, bottom_y, z, width, height, colour, alpha, (strength), (mode)]
## mode 0 = tile (bottom at y), 1 = beam, 2 = glow (centre at y), 3 = lying on a key.
func _put(idx: int, item: Array) -> void:
	var mode := 0.0
	var strength := 1.0
	if item.size() > 7:
		strength = item[7]
		mode = 1.0 if item[4] >= max_height - 0.001 else 2.0
	if item.size() > 8:
		mode = item[8]
	var w: float = item[3]
	var h: float = item[4]
	var m := 0.014 * 2.0
	var cy: float = item[1] + h / 2.0 if mode < 1.5 else item[1]
	var tr := Transform3D(Basis.from_scale(Vector3(w + m, h + m, 1.0)), Vector3(item[0], cy, item[2]))
	if mode == 3.0:
		tr.basis = Basis(Vector3.RIGHT, -PI / 2.0) * tr.basis
	_mm.set_instance_transform(idx, tr)
	var c: Color = item[5]
	_mm.set_instance_color(idx, Color(c.r, c.g, c.b, item[6]))
	_mm.set_instance_custom_data(idx, Color(w, h, mode, strength))


func clear() -> void:
	_next.clear()
	_sparks.clear()
	_mm.visible_instance_count = 0
