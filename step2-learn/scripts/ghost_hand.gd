class_name GhostHand
extends Node3D
## See-through hands that go to the next keys a moment before they are due, and
## the finger number on every falling note. The fingers come from Fingering.

const LEAD := 0.45            # s before a note the hand is on its way
const FOLLOW := 11.0          # how quickly it follows (1/s)
const LABELS := 28
# Relaxed hand, seen from the middle finger (thumb .. little finger), right hand.
const SPREAD := [-0.050, -0.0235, 0.0, 0.0235, 0.046]
const TIP_Z := [-0.020, -0.044, -0.050, -0.044, -0.030]
const KNUCKLE := [Vector3(-0.034, 0.040, 0.075), Vector3(-0.024, 0.064, 0.034), Vector3(-0.003, 0.068, 0.030), Vector3(0.017, 0.064, 0.035), Vector3(0.035, 0.057, 0.044)]
const THICK := [0.0095, 0.0085, 0.0085, 0.008, 0.007]

var keyboard: PianoKeyboard
var highway: NoteHighway
var _groups := [[], []]       # per hand: [{start, end, notes}]
var _hands: Array[Node3D] = []
var _mats: Array[ShaderMaterial] = []
var _bones := [[], []]        # per hand: [upper, lower] capsule per finger
var _tips := [[], []]         # current position per finger
var _palms: Array[MeshInstance3D] = []
var _labels: Array[Label3D] = []
var _notes: Array = []
var _task := -1
var _song := 0                # which song the running calculation belongs to
var _clock := 0.0


func _init(k: PianoKeyboard, h: NoteHighway) -> void:
	keyboard = k
	highway = h
	var shader: Shader = load("res://shaders/ghost.gdshader")
	for hand in 2:
		var root := Node3D.new()
		add_child(root)
		_hands.append(root)
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.render_priority = 3
		_mats.append(mat)
		for f in 5:
			_bones[hand].append([_mesh(root, _capsule(THICK[f] * 1.08), mat), _mesh(root, _capsule(THICK[f]), mat)])
			_tips[hand].append(Vector3.ZERO)
		var ball := SphereMesh.new()
		ball.radius = 0.5
		ball.height = 1.0
		ball.radial_segments = 24
		ball.rings = 12
		_palms.append(_mesh(root, ball, mat))
	for i in LABELS:
		var l := Label3D.new()
		l.font = load("res://fonts/AtkinsonHyperlegible-Bold.ttf")
		l.font_size = 72
		l.pixel_size = 0.00024
		l.outline_size = 22
		l.outline_modulate = Color(0.05, 0.06, 0.09, 0.9)
		l.render_priority = 6
		l.outline_render_priority = 5
		l.visible = false
		add_child(l)
		_labels.append(l)
	visible = false


func _mesh(parent: Node3D, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	parent.add_child(m)
	return m


func _capsule(radius: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = radius
	c.height = 0.05
	c.radial_segments = 14
	c.rings = 4
	return c


## The search takes a moment for long songs, so it runs beside the game.
func set_notes(notes: Array) -> void:
	finish()
	_song += 1
	_notes = notes
	_groups = [[], []]
	var copy := []
	for n: Dictionary in notes:
		copy.append({"pitch": n["pitch"], "start": n["start"], "end": n["end"], "hand": n["hand"]})
	_task = WorkerThreadPool.add_task(func() -> void:
		_apply.call_deferred(Fingering.compute(copy), _song))


## Waits for a running calculation (also needed before quitting).
func finish() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _exit_tree() -> void:
	finish()


func _apply(fingers: PackedInt32Array, song: int) -> void:
	if song != _song or fingers.size() != _notes.size():
		return
	for i in _notes.size():
		_notes[i]["finger"] = fingers[i]
	for hand in 2:
		var list := []
		for n: Dictionary in _notes:
			if n["hand"] != hand or n["finger"] == 0:
				continue
			if list.is_empty() or n["start"] - list[-1]["start"] > PracticeSession.CHORD_WINDOW:
				list.append({"start": n["start"], "end": n["end"], "notes": []})
			list[-1]["notes"].append(n)
			list[-1]["end"] = maxf(list[-1]["end"], n["end"])
		_groups[hand] = list
		if not list.is_empty():
			_tips[hand] = _pose(hand, list[0], 0.0, false)


## Where the five fingertips are for a chord. `press` 0 = above the keys, 1 = down.
func _pose(hand: int, group: Dictionary, press: float, all_done: bool) -> Array:
	var side := 1.0 if hand == 1 else -1.0
	var want := {}
	var centre := 0.0
	var back := 0.0
	for n: Dictionary in group["notes"]:
		var f: int = n["finger"] - 1
		want[f] = n["pitch"]
		centre += keyboard.local_x(n["pitch"]) - SPREAD[f] * side
		if PianoKeyboard.is_black(n["pitch"]):
			back = -0.028
	centre /= want.size()
	var used := want.keys()
	used.sort()
	var out := []
	for f in 5:
		# Fingers without a note keep their place between those that have one.
		var x: float = centre + SPREAD[f] * side
		var lower := -1
		var upper := -1
		for u: int in used:
			if u <= f:
				lower = u
			if u >= f and upper < 0:
				upper = u
		var shift := func(u: int) -> float: return keyboard.local_x(want[u]) - (centre + SPREAD[u] * side)
		if lower >= 0 and upper >= 0:
			x += lerpf(shift.call(lower), shift.call(upper), 0.0 if lower == upper else float(f - lower) / (upper - lower))
		else:
			x += shift.call(maxi(lower, upper))
		var y := PianoKeyboard.WHITE_HEIGHT + 0.024
		var z: float = TIP_Z[f] + back
		if want.has(f):
			var top := PianoKeyboard.key_top_y(want[f])
			y = top + THICK[f] + (0.0 if all_done else 0.016 * (1.0 - press))
			if PianoKeyboard.is_black(want[f]):
				z = minf(z, -0.072)
		out.append(Vector3(x, y, z))
	return out


func update(t: float, waiting: bool, hand_on: Array, delta: float) -> void:
	_clock += delta
	for hand in 2:
		var list: Array = _groups[hand]
		_hands[hand].visible = hand_on[hand] and not list.is_empty()
		if not _hands[hand].visible:
			continue
		# The last chord that has begun; the next one as soon as it comes close.
		var lo := 0
		var hi := list.size()
		while lo < hi:
			var mid := (lo + hi) / 2
			if list[mid]["start"] <= t + 0.001:
				lo = mid + 1
			else:
				hi = mid
		var i := maxi(lo - 1, 0)
		if lo > 0 and lo < list.size() and (t > list[i]["end"] or list[lo]["start"] - t < minf(LEAD, (list[lo]["start"] - list[i]["start"]) * 0.6)):
			i = lo
		var g: Dictionary = list[i]
		var down := 1.0 if t >= g["start"] - 0.03 and t < g["end"] else 0.0
		if waiting and absf(g["start"] - t) < 0.05:
			down = 0.5 + 0.5 * sin(_clock * 7.0)   # tapping: these keys are next
		var goal := _pose(hand, g, down, false)
		var k := 1.0 - exp(-FOLLOW * delta)
		for f in 5:
			var p: Vector3 = _tips[hand][f].lerp(goal[f], k)
			p.y = lerpf(_tips[hand][f].y, goal[f].y, 1.0 - exp(-28.0 * delta))
			_tips[hand][f] = p
		_draw_hand(hand)
	_draw_numbers(t, hand_on)


func _draw_hand(hand: int) -> void:
	var side := 1.0 if hand == 1 else -1.0
	var col := NoteHighway.hand_color(hand, false)
	col.a = 0.85
	_mats[hand].set_shader_parameter("color", col)
	var tips: Array = _tips[hand]
	var wrist := Vector3.ZERO
	for f in 5:
		wrist += tips[f] - Vector3(SPREAD[f] * side, 0, TIP_Z[f])
	wrist /= 5.0
	wrist.y = PianoKeyboard.WHITE_HEIGHT * 0.5
	for f in 5:
		var base: Vector3 = wrist + Vector3(KNUCKLE[f].x * side, KNUCKLE[f].y, KNUCKLE[f].z)
		base.x = lerpf(base.x, tips[f].x, 0.25)
		var middle: Vector3 = base.lerp(tips[f], 0.55) + Vector3(0, 0.016 if f > 0 else 0.004, 0)
		_bone(_bones[hand][f][0], base, middle)
		_bone(_bones[hand][f][1], middle, tips[f])
	_palms[hand].transform = Transform3D(Basis.from_euler(Vector3(0.12, 0, 0)).scaled_local(Vector3(0.080, 0.028, 0.088)), wrist + Vector3(0.004 * side, 0.054, 0.078))


func _bone(m: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	var d := b - a
	var length := maxf(d.length(), 0.001)
	var y := d / length
	var x := y.cross(Vector3.BACK)
	x = Vector3.RIGHT if x.length() < 0.01 else x.normalized()
	var radius: float = (m.mesh as CapsuleMesh).radius
	m.transform = Transform3D(Basis(x, y * ((length + 2.0 * radius) / 0.05), x.cross(y)), (a + b) / 2.0)


func _draw_numbers(t: float, hand_on: Array) -> void:
	var used := 0
	var ahead := highway.max_height / NoteHighway.FALL_SPEED
	for hand in 2:
		if not hand_on[hand] or not highway.visible:
			continue
		var list: Array = _groups[hand]
		var i: int = list.bsearch_custom(t - 0.05, func(g: Dictionary, v: float) -> bool: return g["start"] < v)
		while i < list.size() and list[i]["start"] < t + ahead - 0.1:
			for n: Dictionary in list[i]["notes"]:
				if used >= LABELS / 2 * (hand + 1):
					break
				if n.get("state", 0) != NoteHighway.PENDING:
					continue
				var l := _labels[used]
				used += 1
				l.visible = true
				l.text = str(n["finger"])
				l.modulate = Color.WHITE
				l.position = Vector3(keyboard.local_x(n["pitch"]), highway._base_y + 0.014 + maxf(0.0, n["start"] - t) * NoteHighway.FALL_SPEED, highway._plane_z + 0.006)
			i += 1
	for j in range(used, LABELS):
		_labels[j].visible = false
