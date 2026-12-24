class_name PianoKeyboard
extends Node3D
## Virtual 88-key keyboard at real size (A0 = MIDI 21 to C8 = MIDI 108).
##
## Local axes: +X runs from low to high, -Z points from the front edge of the
## keys to the back (away from the player), +Y is up.
## Origin = front edge of the keys, halfway between the left edge of A0 and
## the right edge of C8. That way a two-point calibration (front left and
## front right corner) can place the keyboard exactly.

const LOWEST_NOTE := 21
const HIGHEST_NOTE := 108

# Standard dimensions of an acoustic/digital keyboard, in metres.
const WHITE_WIDTH := 0.0235
const WHITE_LENGTH := 0.150
const WHITE_HEIGHT := 0.012
const BLACK_WIDTH := 0.0137
const BLACK_LENGTH := 0.095
const BLACK_HEIGHT := 0.010
const KEY_GAP := 0.0008

## Offset of each black key from the seam between the two white
## keys it sits between (in metres). On a real piano C#/D# and
## F#/G#/A# are not exactly on the seams but shifted slightly outwards.
const BLACK_SHIFT := {1: -0.0020, 3: 0.0020, 6: -0.0028, 8: 0.0, 10: 0.0028}

const COLOR_WHITE := Color(0.95, 0.95, 0.95, 0.45)
const COLOR_BLACK := Color(0.25, 0.25, 0.30, 0.85)
const COLOR_HIT_LOW := Color(0.2, 0.6, 1.0, 0.9)
const COLOR_HIT_HIGH := Color(1.0, 0.35, 0.15, 0.95)

var _keys := {}            # MIDI note -> MeshInstance3D
var _materials := {}       # MIDI note -> StandardMaterial3D
var _base_y := {}          # MIDI note -> rest height
var total_width := 0.0


func _ready() -> void:
	_build()


static func is_black(note: int) -> bool:
	return (note % 12) in [1, 3, 6, 8, 10]


## X position of the centre of a key, measured from the left edge of A0.
static func key_center_x(note: int) -> float:
	var whites_before := 0
	for n in range(LOWEST_NOTE, note):
		if not is_black(n):
			whites_before += 1
	if not is_black(note):
		return (whites_before + 0.5) * WHITE_WIDTH
	# Black key: seam between the previous and next white key + small shift.
	return whites_before * WHITE_WIDTH + BLACK_SHIFT[note % 12]


static func white_key_count() -> int:
	var c := 0
	for n in range(LOWEST_NOTE, HIGHEST_NOTE + 1):
		if not is_black(n):
			c += 1
	return c


func _build() -> void:
	total_width = white_key_count() * WHITE_WIDTH
	var half := total_width / 2.0
	for note in range(LOWEST_NOTE, HIGHEST_NOTE + 1):
		var black := is_black(note)
		var mesh := BoxMesh.new()
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = COLOR_BLACK if black else COLOR_WHITE
		var mi := MeshInstance3D.new()
		mi.name = "Key%d" % note
		var x := key_center_x(note) - half
		var y: float
		var z: float
		if black:
			mesh.size = Vector3(BLACK_WIDTH - KEY_GAP, BLACK_HEIGHT, BLACK_LENGTH)
			y = WHITE_HEIGHT + BLACK_HEIGHT / 2.0
			z = -(WHITE_LENGTH - BLACK_LENGTH / 2.0)
		else:
			mesh.size = Vector3(WHITE_WIDTH - KEY_GAP, WHITE_HEIGHT, WHITE_LENGTH)
			y = WHITE_HEIGHT / 2.0
			z = -WHITE_LENGTH / 2.0
		mesh.material = mat
		mi.mesh = mesh
		mi.position = Vector3(x, y, z)
		add_child(mi)
		_keys[note] = mi
		_materials[note] = mat
		_base_y[note] = y


## Lights up a key; the colour runs from blue (soft) to orange (hard).
func set_key(note: int, pressed: bool, velocity: int = 64) -> void:
	if not _keys.has(note):
		return
	var mat: StandardMaterial3D = _materials[note]
	var mi: MeshInstance3D = _keys[note]
	if pressed:
		var t := clampf(velocity / 127.0, 0.0, 1.0)
		mat.albedo_color = COLOR_HIT_LOW.lerp(COLOR_HIT_HIGH, t)
		mi.position.y = _base_y[note] - 0.004
	else:
		mat.albedo_color = COLOR_BLACK if is_black(note) else COLOR_WHITE
		mi.position.y = _base_y[note]


func release_all() -> void:
	for note in _keys.keys():
		set_key(note, false)


## Places the keyboard so that the front left corner of A0 is at `left` and the
## front right corner of C8 at `right`. `up` is the world vertical.
## Returns the measured width (to check against total_width).
func place_by_corners(left: Vector3, right: Vector3, up: Vector3 = Vector3.UP) -> float:
	var x_axis := right - left
	x_axis -= up * x_axis.dot(up)   # keep horizontal
	var measured := x_axis.length()
	if measured < 0.1:
		return measured
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(up).normalized()   # points towards the player
	var y_axis := z_axis.cross(x_axis).normalized()
	var mid := (left + right) / 2.0
	global_transform = Transform3D(Basis(x_axis, y_axis, z_axis), mid)
	return measured
