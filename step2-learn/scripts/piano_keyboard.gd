class_name PianoKeyboard
extends Node3D
## Virtual keyboard at real size, normally 88 keys (A0 = MIDI 21 to C8 = MIDI 108).
##
## Local axes: +X runs from low to high, -Z points from the front edge of the
## keys to the back (away from the player), +Y is up.
## Origin = front edge of the keys, halfway between the left edge of A0 and
## the right edge of C8, at the bottom of the white keys.
##
## Every key has three layers that are combined each frame:
##   1. pressed (real piano)      -> colour by velocity or feedback colour
##   2. flash (hit/wrong)         -> short colour that fades out
##   3. hint (note is coming)     -> colour of the note, strength 0..1

## The keys of the connected piano: 88 unless set_range() says something else.
static var lowest := 21
static var highest := 108

# Standard dimensions of an acoustic/digital keyboard, in metres.
const WHITE_WIDTH := 0.0235
const WHITE_LENGTH := 0.150
const WHITE_HEIGHT := 0.012
const BLACK_WIDTH := 0.0137
const BLACK_LENGTH := 0.095
const BLACK_HEIGHT := 0.010
const KEY_GAP := 0.0008

## Offset of each black key from the seam between the two white
## keys it sits between (in metres).
const BLACK_SHIFT := {1: -0.0020, 3: 0.0020, 6: -0.0028, 8: 0.0, 10: 0.0028}

const COLOR_WHITE := Color(0.95, 0.95, 0.95, 0.45)
const COLOR_BLACK := Color(0.25, 0.25, 0.30, 0.85)
const COLOR_HIT_LOW := Color(0.2, 0.6, 1.0, 0.9)
const COLOR_HIT_HIGH := Color(1.0, 0.35, 0.15, 0.95)

## Visibility of the keys themselves (hints and key presses stay visible).
## 1 = solid, 0.35 = faint, 0 = only keys that light up, HIDDEN = nothing at all.
const HIDDEN := -1.0
var base_alpha := 1.0:
	set(v):
		base_alpha = v
		_dirty_all()

var _keys := {}            # MIDI note -> MeshInstance3D
var _materials := {}       # MIDI note -> StandardMaterial3D
var _base_y := {}          # MIDI note -> rest height
var _pressed := {}         # note -> Color (pressed)
var _flash := {}           # note -> [Color, remaining time, total time]
var _hint := {}            # note -> [Color, strength]
var _dirty := {}
var total_width := 0.0


var _covers := {}          # black note -> invisible body that hides what is behind it


func _ready() -> void:
	_build()


## Another number of keys: build them again.
func set_range(low: int, high: int) -> void:
	if low == lowest and high == highest:
		return
	lowest = low
	highest = high
	for n: int in _keys:
		_keys[n].queue_free()
	for n: int in _covers:
		_covers[n].queue_free()
	for d: Dictionary in [_keys, _covers, _materials, _base_y, _pressed, _flash, _hint, _dirty]:
		d.clear()
	_build()
	_dirty_all()


## A white key has the shape of a real one: narrow between the black keys.
static func white_mesh(note: int) -> ArrayMesh:
	var x := key_center_x(note)
	var left := -(WHITE_WIDTH - KEY_GAP) / 2.0
	var right := -left
	var back_left := left
	var back_right := right
	if note > lowest and is_black(note - 1):
		back_left = maxf(left, key_center_x(note - 1) + BLACK_WIDTH / 2.0 + 0.0015 - x)
	if note < highest and is_black(note + 1):
		back_right = minf(right, key_center_x(note + 1) - BLACK_WIDTH / 2.0 - 0.0015 - x)
	var front_length := WHITE_LENGTH - BLACK_LENGTH - 0.0015
	var z0 := WHITE_LENGTH / 2.0
	var z1 := z0 - front_length
	var z2 := -z0
	var h := WHITE_HEIGHT / 2.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var quad := func(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:   # clockwise, seen from outside
		for v: Vector3 in [a, b, c, a, c, d]:
			st.add_vertex(v)
	quad.call(Vector3(left, h, z1), Vector3(right, h, z1), Vector3(right, h, z0), Vector3(left, h, z0))
	quad.call(Vector3(back_left, h, z2), Vector3(back_right, h, z2), Vector3(back_right, h, z1), Vector3(back_left, h, z1))
	# The walls all around; none inside, it would shine through.
	var edge := [Vector2(left, z0), Vector2(right, z0), Vector2(right, z1), Vector2(back_right, z1), Vector2(back_right, z2),
		Vector2(back_left, z2), Vector2(back_left, z1), Vector2(left, z1)]
	for k in edge.size():
		var a: Vector2 = edge[k]
		var b: Vector2 = edge[(k + 1) % edge.size()]
		if not a.is_equal_approx(b):
			quad.call(Vector3(a.x, h, a.y), Vector3(b.x, h, b.y), Vector3(b.x, -h, b.y), Vector3(a.x, -h, a.y))
	return st.commit()


## Writes only depth: colours behind a real black key stay behind it, seen from any side.
func _build_cover(note: int, at: Vector3) -> void:
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode unshaded, shadows_disabled, depth_draw_always;\nvoid fragment() { ALBEDO = vec3(0.0); ALPHA = 0.0; }"
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = -10
	var mesh := BoxMesh.new()
	mesh.size = Vector3(BLACK_WIDTH - KEY_GAP, BLACK_HEIGHT, BLACK_LENGTH) - Vector3.ONE * 0.001
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	add_child(mi)
	_covers[note] = mi


static func is_black(note: int) -> bool:
	return (note % 12) in [1, 3, 6, 8, 10]


## X position of the centre of a key, measured from the left edge of A0.
static func key_center_x(note: int) -> float:
	var whites_before := 0
	for n in range(lowest, note):
		if not is_black(n):
			whites_before += 1
	if not is_black(note):
		return (whites_before + 0.5) * WHITE_WIDTH
	return whites_before * WHITE_WIDTH + BLACK_SHIFT[note % 12]


static func white_key_count() -> int:
	var c := 0
	for n in range(lowest, highest + 1):
		if not is_black(n):
			c += 1
	return c


static func nominal_width() -> float:
	return white_key_count() * WHITE_WIDTH


## Local X of the centre of a key (origin = middle of the keyboard).
func local_x(note: int) -> float:
	return key_center_x(note) - total_width / 2.0


## The key that a ray hits (world coordinates), or -1.
func note_at(from: Vector3, dir: Vector3) -> int:
	var o := to_local(from)
	var d := global_transform.basis.inverse() * dir
	for black: bool in [true, false]:   # black keys lie on top
		var top := WHITE_HEIGHT + BLACK_HEIGHT if black else WHITE_HEIGHT
		if absf(d.y) < 0.0001 or (top - o.y) / d.y <= 0.0:
			continue
		var p := o + d * ((top - o.y) / d.y)
		if p.z < -WHITE_LENGTH or p.z > (-(WHITE_LENGTH - BLACK_LENGTH) if black else 0.0):
			continue
		for note in range(lowest, highest + 1):
			if is_black(note) == black and absf(p.x - local_x(note)) <= key_width(note) / 2.0:
				return note
	return -1


## Top of a key in local Y.
static func key_top_y(note: int) -> float:
	return WHITE_HEIGHT + BLACK_HEIGHT if is_black(note) else WHITE_HEIGHT


static func key_width(note: int) -> float:
	return BLACK_WIDTH if is_black(note) else WHITE_WIDTH


func _build() -> void:
	total_width = nominal_width()
	var half := total_width / 2.0
	for note in range(lowest, highest + 1):
		var black := is_black(note)
		var mesh: Mesh
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = COLOR_BLACK if black else COLOR_WHITE
		# Always draw black keys above the white ones (transparency sorting).
		mat.render_priority = 1 if black else 0
		var mi := MeshInstance3D.new()
		mi.name = "Key%d" % note
		var x := key_center_x(note) - half
		var y: float
		var z: float
		if black:
			var box := BoxMesh.new()
			box.size = Vector3(BLACK_WIDTH - KEY_GAP, BLACK_HEIGHT, BLACK_LENGTH)
			mesh = box
			y = WHITE_HEIGHT + BLACK_HEIGHT / 2.0
			z = -(WHITE_LENGTH - BLACK_LENGTH / 2.0)
		else:
			mesh = white_mesh(note)
			y = WHITE_HEIGHT / 2.0
			z = -WHITE_LENGTH / 2.0
		mi.mesh = mesh
		mi.material_override = mat
		mi.position = Vector3(x, y, z)
		if black:
			_build_cover(note, mi.position)
		add_child(mi)
		_keys[note] = mi
		_materials[note] = mat
		_base_y[note] = y


## Real key pressed/released. Without a colour: blue (soft) to orange (hard).
func set_key(note: int, pressed: bool, velocity: int = 64, color = null) -> void:
	if not _keys.has(note):
		return
	if pressed:
		if color == null:
			var t := clampf(velocity / 127.0, 0.0, 1.0)
			color = COLOR_HIT_LOW.lerp(COLOR_HIT_HIGH, t)
		_pressed[note] = color
	else:
		_pressed.erase(note)
	_dirty[note] = true


## Short coloured flash (e.g. green = hit, red = wrong).
func flash(note: int, color: Color, seconds: float = 0.35) -> void:
	if not _keys.has(note):
		return
	_flash[note] = [color, seconds, seconds]
	_dirty[note] = true


## Announces a note: colour and strength 0..1. Strength 0 = gone.
func set_hint(note: int, color: Color, strength: float) -> void:
	if not _keys.has(note):
		return
	if strength <= 0.001:
		if _hint.has(note):
			_hint.erase(note)
			_dirty[note] = true
		return
	_hint[note] = [color, strength]
	_dirty[note] = true


func clear_hints() -> void:
	for n in _hint.keys():
		_dirty[n] = true
	_hint.clear()


func release_all() -> void:
	for n in _pressed.keys():
		_dirty[n] = true
	_pressed.clear()


func _dirty_all() -> void:
	for n in _keys.keys():
		_dirty[n] = true


func _process(delta: float) -> void:
	for n in _flash.keys():
		_flash[n][1] -= delta
		_dirty[n] = true
		if _flash[n][1] <= 0.0:
			_flash.erase(n)
	if _dirty.is_empty():
		return
	for n in _dirty.keys():
		_apply(n)
	_dirty.clear()


func _apply(note: int) -> void:
	var black := is_black(note)
	var base: Color = COLOR_BLACK if black else COLOR_WHITE
	base.a *= maxf(base_alpha, 0.0)
	var c := base
	var down := 0.0
	if _hint.has(note):
		var h: Color = _hint[note][0]
		var s: float = _hint[note][1]
		var target := Color(h.r, h.g, h.b, maxf(0.75 + 0.2 * clampf((s - 0.7) / 0.3, 0.0, 1.0), base.a))
		c = base.lerp(target, clampf(s, 0.0, 1.0))
		down = 0.002 * s
	if _pressed.has(note):
		c = _pressed[note]
		down = 0.004
	if _flash.has(note):
		var f: Color = _flash[note][0]
		var k: float = _flash[note][1] / _flash[note][2]
		c = c.lerp(Color(f.r, f.g, f.b, 0.95), clampf(k, 0.0, 1.0))
	_materials[note].albedo_color = c
	_keys[note].visible = c.a > 0.01 and base_alpha > HIDDEN
	_keys[note].position.y = _base_y[note] - down
	if _covers.has(note):
		_covers[note].position.y = _base_y[note] - down


## Places the keyboard so that the front left corner of A0 is at `left` and the
## front right corner of C8 at `right`. `up` is the world vertical.
## With `stretch` the keyboard is scaled in width to the measured
## width (real pianos differ a few mm from the standard size).
## Returns the measured width.
func place_by_corners(left: Vector3, right: Vector3, up: Vector3 = Vector3.UP, stretch: bool = false) -> float:
	var x_axis := right - left
	x_axis -= up * x_axis.dot(up)   # keep horizontal
	var measured := x_axis.length()
	if measured < 0.1:
		return measured
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(up).normalized()   # points towards the player
	var y_axis := z_axis.cross(x_axis).normalized()
	var mid := (left + right) / 2.0
	var sx := measured / total_width if stretch else 1.0
	global_transform = Transform3D(Basis(x_axis * sx, y_axis, z_axis), mid)
	return measured
