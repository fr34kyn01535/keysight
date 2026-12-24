class_name KeyboardFinder
extends RefCounted
## Finds the real keyboard in pictures of the headset's cameras, without AI: the
## pattern of black and white keys is known, so the place is calculated where that
## pattern fits the pictures best. It needs a rough guess (within about 5 cm).
##
## A camera is {"lens": [fx, fy, cx, cy, k1, k2, k3, k4], "at": Transform3D}: a fisheye
## lens (Kannala-Brandt) and its place in the room, with x right, y down, z forward.
## Places of the keyboard are those of PianoKeyboard: origin in the middle of the front
## edge, at the bottom of the white keys. Safe to use in a thread.

const PARTS := 7               # brightness is compared per part of the keyboard
const MIN_CONTRAST := 12.0     # grey levels between black and white keys
const MIN_FIT := 0.62          # correlation of a part that counts as seen
const MIN_PARTS := 4           # so many parts must be seen (the rest may be under hands)
const MAX_EDGE_ERROR := 0.8    # pixels, half of the edges are closer
const MAX_APART := 0.008       # m, between the results of the two cameras
const MAX_SHIFT := 0.07        # m
const MAX_TURN := 0.10         # rad
# Shift x, y, z (m), turn x, y, z (rad), width. How far each may reasonably be off.
const STEPS: Array[float] = [0.001, 0.001, 0.001, 0.002, 0.001, 0.001, 0.001]
const SPREAD: Array[float] = [0.05, 0.05, 0.05, 0.004, 0.05, 0.004, 0.0007]   # a piano is level and has a standard width

static var _points := PackedVector3Array()
static var _white := PackedByteArray()
static var _part := PackedInt32Array()


static var _piano := Vector2i.ZERO    # the keys the points were made for


static func _make_points() -> void:
	var piano := Vector2i(PianoKeyboard.lowest, PianoKeyboard.highest)
	if not _points.is_empty() and _piano == piano:
		return
	_piano = piano
	_part.clear()
	var w := PianoKeyboard.nominal_width()
	var blacks: Array[float] = []
	var points := PackedVector3Array()
	var white := PackedByteArray()
	var top := PianoKeyboard.WHITE_HEIGHT
	for n in range(PianoKeyboard.lowest, PianoKeyboard.highest + 1):
		if PianoKeyboard.is_black(n):
			var x := PianoKeyboard.key_center_x(n) - w / 2.0
			blacks.append(x)
			for z: float in [-0.130, -0.112, -0.094, -0.076, -0.062]:
				for dx: float in [-0.0025, 0.0025]:
					points.append(Vector3(x + dx, top + PianoKeyboard.BLACK_HEIGHT, z))
					white.append(0)
	var x := -w / 2.0 + 0.004
	while x < w / 2.0 - 0.003:
		var near := INF
		for b in blacks:
			near = minf(near, absf(b - x))
		if near > 0.0095:
			for z: float in [-0.125, -0.100, -0.075]:
				points.append(Vector3(x, top, z))
				white.append(1)
		for z: float in [-0.043, -0.024, -0.006]:
			points.append(Vector3(x, top, z))
			white.append(1)
		points.append(Vector3(x, top - 0.004, 0.014))   # the dark strip in front of the keys
		white.append(0)
		x += 0.0047
	for p in points:
		_part.append(clampi(int((p.x / w + 0.5) * PARTS), 0, PARTS - 1))
	_white = white
	_points = points


## Where the points of a keyboard at `at` are in the picture: x, y, x, y, ... in pixels.
static func project(points: PackedVector3Array, at: Transform3D, cam: Dictionary, shrink := 1.0) -> PackedFloat32Array:
	var l: Array = cam["lens"]
	var k1: float = l[4]
	var k2: float = l[5]
	var k3: float = l[6]
	var k4: float = l[7]
	var fx: float = l[0] / shrink
	var fy: float = l[1] / shrink
	var cx: float = (l[2] + 0.5) / shrink - 0.5
	var cy: float = (l[3] + 0.5) / shrink - 0.5
	var seen: PackedVector3Array = ((cam["at"] as Transform3D).affine_inverse() * at) * points
	var out := PackedFloat32Array()
	out.resize(seen.size() * 2)
	var i := 0
	for p in seen:
		var r := sqrt(p.x * p.x + p.y * p.y)
		var a := atan2(r, p.z)
		var a2 := a * a
		var d := a * (1.0 + a2 * (k1 + a2 * (k2 + a2 * (k3 + a2 * k4)))) / maxf(r, 1e-9)
		out[i] = fx * p.x * d + cx
		out[i + 1] = fy * p.y * d + cy
		i += 2
	return out


## Grey values at those places; -1 outside the picture.
static func _sample(grey: PackedByteArray, w: int, h: int, xy: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := xy.size() / 2
	out.resize(n)
	for i in n:
		var x := xy[i * 2]
		var y := xy[i * 2 + 1]
		if x < 0.0 or y < 0.0 or x >= w - 1 or y >= h - 1:
			out[i] = -1.0
			continue
		var xi := int(x)
		var yi := int(y)
		var fx := x - xi
		var o := yi * w + xi
		var up := grey[o] + (grey[o + 1] - grey[o]) * fx
		var down := grey[o + w] + (grey[o + w + 1] - grey[o + w]) * fx
		out[i] = up + (down - up) * (y - yi)
	return out


## Per part of the keyboard: [grey of black, grey of white, correlation, share in view].
static func _levels(values: PackedFloat32Array) -> Array:
	var out := []
	var groups := []
	for i in PARTS * 2:
		groups.append(PackedFloat32Array())
	var total := PackedInt32Array()
	total.resize(PARTS)
	for i in values.size():
		total[_part[i]] += 1
		if values[i] >= 0.0:
			groups[_part[i] * 2 + _white[i]].append(values[i])
	for p in PARTS:
		var b: PackedFloat32Array = groups[p * 2]
		var w: PackedFloat32Array = groups[p * 2 + 1]
		var n := b.size() + w.size()
		if b.size() < 10 or w.size() < 10:
			out.append([0.0, 0.0, 0.0, 0.0])
			continue
		var mb := 0.0
		var mw := 0.0
		var sq := 0.0
		for v in b:
			mb += v
			sq += v * v
		for v in w:
			mw += v
			sq += v * v
		var mean := (mb + mw) / n
		mb /= b.size()
		mw /= w.size()
		var share := float(w.size()) / n
		var corr := (mw - mb) * sqrt(share * (1.0 - share)) / sqrt(maxf(sq / n - mean * mean, 1e-6))
		b.sort()   # the median ignores hands and reflections
		w.sort()
		out.append([b[b.size() / 2], w[w.size() / 2], corr, float(n) / total[p]])
	return out


static func _moved(guess: Transform3D, q: Array) -> Transform3D:
	var turn := Basis.from_euler(Vector3(q[3], q[4], q[5]))
	return guess * Transform3D(turn.scaled_local(Vector3(q[6], 1, 1)), Vector3(q[0], q[1], q[2]))


static func _shrunk(picture: Image, times: int) -> Image:
	var img: Image = picture.duplicate()
	for i in times:
		img.shrink_x2()
	return img


## Which picture belongs to which camera, and roughly how far the keyboard is off.
## Returns [[picture or null per camera], start values].
static func _match(pictures: Array, cams: Array, guess: Transform3D) -> Array:
	var small := pictures.map(func(p: Image) -> Image: return _shrunk(p, 2))
	var pick := PackedInt32Array()
	for i in range(0, _points.size(), 4):
		pick.append(i)
	var points := PackedVector3Array()
	for i in pick:
		points.append(_points[i])
	var best_sum := -INF
	var best := [[], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0]]
	for z: float in [0.0, -0.02, 0.02, -0.04, 0.04]:
		for step in 13:
			var x := (step - 6) * 0.008
			var q := [x, 0.0, z, 0.0, 0.0, 0.0, 1.0]
			var chosen := []
			var sum := -0.4 * (absf(x) + absf(z))   # equally good: the nearest one
			for cam: Dictionary in cams:
				var xy := project(points, _moved(guess, q), cam, 4.0)
				var top := 0.0
				var top_i := -1
				for i in small.size():
					var v := _sample(small[i].get_data(), small[i].get_width(), small[i].get_height(), xy)
					var c := _correlation(v, pick)
					if c > top:
						top = c
						top_i = i
				chosen.append(top_i)
				sum += top
			if sum > best_sum:
				best_sum = sum
				best = [chosen, q]
	return best


## Looks for the keyboard in a wide area, when it isn't where it should be: every time
## the headset is put on, the system may begin a new room with another origin. `guesses`
## are places to look around. Takes some seconds.
static func search(pictures: Array, cams: Array, guesses: Array) -> Dictionary:
	_make_points()
	var small := []
	for p: Image in _distinct(pictures):
		var img := _shrunk(p, 2)
		small.append([img.get_data(), img.get_width(), img.get_height()])
	var few := _some_points(26)
	var many := _some_points(6)
	var places := []   # first roughly: height, depth, direction
	for guess: Transform3D in guesses:
		guess = guess.orthonormalized()
		for turn in range(-5, 6):
			for y in range(-4, 5):
				for z in range(-6, 7):
					places.append(guess * Transform3D(Basis(Vector3.UP, turn * 0.105), Vector3(0, y * 0.04, z * 0.04)))
	var rated := _in_parallel(places, func(at: Transform3D) -> Array:
		var best := [-INF, at]
		for x in range(-2, 3):
			var there := at * Transform3D(Basis.IDENTITY, Vector3(x * 0.15, 0, 0))
			var r := _rate(small, cams, few, there)
			if r > best[0]:
				best = [r, there]
		return best)
	# Then along the keys: the pattern repeats every octave, but only one place fits to the ends.
	rated = _in_parallel(rated.slice(0, 60).map(func(e: Array) -> Transform3D: return e[1]), func(at: Transform3D) -> Array:
		var best := [-INF, at]
		for x in range(-12, 13):
			var there := at * Transform3D(Basis.IDENTITY, Vector3(x * 0.012, 0, 0))
			var r := _rate(small, cams, many, there)
			if r > best[0]:
				best = [r, there]
		return best)
	# Then finer and finer in every direction.
	rated = _in_parallel(rated.slice(0, 16).map(func(e: Array) -> Transform3D: return e[1]), func(at: Transform3D) -> Array:
		var best := [_rate(small, cams, many, at), at]
		for step: float in [0.02, 0.01, 0.005]:
			for round_no in 5:
				var from: Transform3D = best[1]
				for d: Vector4 in [Vector4(0, 0, 1, 0), Vector4(0, 1, 0, 0), Vector4(0.4, 0, 0, 0), Vector4(0, 1, -1, 0), Vector4(0, 1, 1, 0), Vector4(0, 0, 0, 2)]:
					for way: float in [-step, step]:
						var there := from * Transform3D(Basis(Vector3.UP, d.w * way), Vector3(d.x, d.y, d.z) * way)
						var r := _rate(small, cams, many, there)
						if r > best[0]:
							best = [r, there]
				if best[1] == from:
					break
		return best)
	# The same pattern fits an octave (and almost a fourth or fifth) further too, but then one end hangs in the air:
	# compare the neighbours and take the place where most keys are really there.
	var tried := []
	for e: Array in rated:
		if tried.size() >= 6:
			break
		var at: Transform3D = e[1]
		if not tried.any(func(t: Transform3D) -> bool: return t.origin.distance_to(at.origin) < 0.01):
			tried.append(at)
	var best := {}
	var best_score := 0.0
	for round_no in 3:
		var results := _in_parallel(tried, func(at: Transform3D) -> Array:
			var r := find(pictures, cams, at)
			var score := 0.0
			if r["ok"] and r["cameras"] == 2:   # far away: both cameras must see it
				score = r["each"][0]["seen"] + r["each"][1]["seen"] - r["edge_error"]
			return [score, r])
		if results[0][0] > best_score:
			best_score = results[0][0]
			best = results[0][1]
		elif round_no > 0:
			break
		if best.is_empty():
			break
		tried = [-14, -7, -4, -3, 3, 4, 7, 14].map(func(n: int) -> Transform3D: return (best["at"] as Transform3D) * Transform3D(Basis.IDENTITY, Vector3(n * PianoKeyboard.WHITE_WIDTH, 0, 0)))
	if best_score < 2 * (PARTS - 1) - 1:
		return {"ok": false, "why": "not found in a wide area either"}
	return best


## Runs `work` for every item on a few threads and sorts the results, best first.
static func _in_parallel(items: Array, work: Callable) -> Array:
	var out := []
	out.resize(items.size())
	var id := WorkerThreadPool.add_group_task(func(i: int) -> void: out[i] = work.call(items[i]), items.size(), 5)
	WorkerThreadPool.wait_for_group_task_completion(id)
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return out


## [points of the keyboard, their numbers], only every n-th.
static func _some_points(every: int) -> Array:
	var points := PackedVector3Array()
	var pick := PackedInt32Array()
	for i in range(0, _points.size(), every):
		points.append(_points[i])
		pick.append(i)
	return [points, pick]


## How well a keyboard at this place would explain the pictures (0..1 per camera).
static func _rate(small: Array, cams: Array, points: Array, at: Transform3D) -> float:
	var sum := 0.0
	for cam: Dictionary in cams:
		var xy := project(points[0], at, cam, 4.0)
		var top := 0.0
		for d: Array in small:
			top = maxf(top, _correlation(_sample(d[0], d[1], d[2], xy), points[1]))
		sum += top
	return sum


## One bright picture of each camera; several look (almost) the same.
static func _distinct(pictures: Array) -> Array:
	var out := []
	var seen := []
	for p: Image in pictures:
		var t := _shrunk(p, 5).get_data()
		var mean := 0.0
		for v in t:
			mean += v
		mean /= t.size()
		if mean < 25.0:   # the dark ones for the controllers
			continue
		var new := true
		for u: PackedByteArray in seen:
			var diff := 0.0
			for i in t.size():
				diff += absi(t[i] - u[i])
			new = new and diff / t.size() > mean * 0.25
		if new:
			seen.append(t)
			out.append(p)
	return out if not out.is_empty() else pictures


static func _correlation(values: PackedFloat32Array, pick: PackedInt32Array) -> float:
	var n := 0
	var sv := 0.0
	var svv := 0.0
	var sw := 0.0
	var svw := 0.0
	for i in values.size():
		var v := values[i]
		if v < 0.0:
			continue
		n += 1
		sv += v
		svv += v * v
		if _white[pick[i]] == 1:
			sw += 1.0
			svw += v
	if n < values.size() / 4:
		return 0.0
	var var_v := svv / n - (sv / n) * (sv / n)
	var var_w := sw / n - (sw / n) * (sw / n)
	return (svw / n - sv / n * sw / n) / sqrt(maxf(var_v * var_w, 1e-9)) * n / values.size()


## Returns {"ok", "why", "at": Transform3D (without scale), "cameras", "apart": m, ...}.
static func find(pictures: Array, cams: Array, guess: Transform3D) -> Dictionary:
	_make_points()
	guess = guess.orthonormalized()
	var found := _match(pictures, cams, guess)
	var q: Array = found[1].duplicate()
	var used := []   # [picture, camera]
	for c in cams.size():
		if found[0].size() > c and found[0][c] >= 0:
			used.append([pictures[found[0][c]], cams[c]])
	if used.is_empty():
		return {"ok": false, "why": "not in view"}
	for level: Array in [[2, 5], [1, 5], [0, 4]]:   # coarse to fine: [times halved, rounds]
		var shrink := float(1 << level[0])
		var data := used.map(func(u: Array) -> Array:
			var img := _shrunk(u[0], level[0])
			return [img.get_data(), img.get_width(), img.get_height(), u[1]])
		for round_no in level[1]:
			if _improve(data, guess, q, shrink) < 0.0002:
				break
	# Brightness depends on shadows, so the last word is for the edges of the keys.
	# Every camera works on its own: only if they agree the result can be trusted.
	var results := []
	var each := []   # what every camera says on its own
	for u: Array in used:
		var r := _finish(u[0], u[1], guess, q)
		each.append(r)
		if r["why"] == "":
			results.append(r)
		elif used.size() == 1 or (u == used[-1] and results.is_empty()):
			return {"ok": false, "why": r["why"], "used": used, "each": each}
	var first: Transform3D = results[0]["at"]
	if results.size() == 1:
		return {"ok": true, "at": first, "cameras": 1, "apart": 0.0, "edge_error": results[0]["edge_error"], "width": results[0]["width"], "why": "", "used": used, "each": each}
	var second: Transform3D = results[1]["at"]
	var apart := maxf((first * Vector3(-0.5, 0, 0)).distance_to(second * Vector3(-0.5, 0, 0)), (first * Vector3(0.5, 0, 0)).distance_to(second * Vector3(0.5, 0, 0)))
	return {"ok": apart < MAX_APART, "at": first.interpolate_with(second, 0.5), "cameras": 2, "apart": apart,
		"edge_error": maxf(results[0]["edge_error"], results[1]["edge_error"]), "width": (results[0]["width"] + results[1]["width"]) / 2.0,
		"why": "" if apart < MAX_APART else "cameras disagree by %.0f mm" % (apart * 1000.0), "used": used, "each": each}


## A camera picture with the outlines of the white keys drawn where `places` say they are:
## [[Transform3D, Color], ...]. Shows at a glance how well they fit.
static func draw(picture: Image, cam: Dictionary, places: Array) -> Image:
	var img: Image = picture.duplicate()
	img.convert(Image.FORMAT_RGB8)
	var w := PianoKeyboard.nominal_width()
	for place: Array in places:
		var points := PackedVector3Array()
		for n in range(PianoKeyboard.lowest, PianoKeyboard.highest + 1):
			if PianoKeyboard.is_black(n):
				continue   # stay visible
			var x := PianoKeyboard.key_center_x(n) - w / 2.0
			var y := PianoKeyboard.key_top_y(n)
			var half := PianoKeyboard.key_width(n) / 2.0
			var back := -PianoKeyboard.WHITE_LENGTH
			var front := 0.0
			var end := back + PianoKeyboard.BLACK_LENGTH
			for k in 61:
				points.append(Vector3(x - half + 2.0 * half * k / 60.0, y, front))
				points.append(Vector3(x - half, y, lerpf(front, end, k / 60.0)))
				points.append(Vector3(x + half, y, lerpf(front, end, k / 60.0)))
		var xy := project(points, place[0], cam)
		for i in points.size():
			var p := Vector2i(floori(xy[i * 2]), floori(xy[i * 2 + 1]))
			if p.x >= 0 and p.y >= 0 and p.x < img.get_width() and p.y < img.get_height():
				img.set_pixelv(p, place[1])
	return img


## The exact place according to one camera.
static func _finish(picture: Image, cam: Dictionary, guess: Transform3D, start: Array) -> Dictionary:
	var q := start.duplicate()
	q[6] = 1.0
	var data := [[picture.get_data(), picture.get_width(), picture.get_height(), cam]]
	var half := 0.0055
	var error := INF
	for reach: float in [5.0, 4.0, 3.0, 3.0, 2.5, 2.5, 2.5, 2.5, 2.5]:
		var r := _improve_edges(data, guess, q, half, reach)
		half = r[0]
		error = r[2]
		if r[1] < 0.0001:
			break
	var at := _moved(guess, q)
	var img := _shrunk(picture, 1)
	var seen := 0
	for l: Array in _levels(_sample(img.get_data(), img.get_width(), img.get_height(), project(_points, at, cam, 2.0))):
		if l[2] > MIN_FIT and l[3] > 0.8 and l[1] - l[0] > MIN_CONTRAST:
			seen += 1
	var why := ""
	if seen < MIN_PARTS:
		why = "only %d of %d parts seen" % [seen, PARTS]
	elif error > MAX_EDGE_ERROR:
		why = "edges don't match (%.2f pixels)" % error
	elif Vector3(q[0], q[1], q[2]).length() > MAX_SHIFT or Vector3(q[3], q[4], q[5]).length() > MAX_TURN:
		why = "too far from where it was expected"
	elif absf(q[6] - 1.0) > 0.02:
		why = "width doesn't match"
	return {"at": at.orthonormalized(), "width": q[6], "edge_error": error, "seen": seen, "why": why}


## One Gauss-Newton round on `q`; returns how far the keyboard moved (m).
static func _improve(data: Array, guess: Transform3D, q: Array, shrink: float) -> float:
	var n := STEPS.size()
	var a := []    # normal equations
	var b := []
	for i in n:
		var row := []
		row.resize(n)
		row.fill(0.0)
		var weight := 1.0 / (SPREAD[i] * SPREAD[i])
		row[i] = weight
		a.append(row)
		b.append(-weight * (q[i] - (1.0 if i == 6 else 0.0)))
	for d: Array in data:
		var now := _sample(d[0], d[1], d[2], project(_points, _moved(guess, q), d[3], shrink))
		var levels := _levels(now)
		var slopes := []
		for i in n:
			var q2 := q.duplicate()
			q2[i] += STEPS[i]
			slopes.append(_sample(d[0], d[1], d[2], project(_points, _moved(guess, q2), d[3], shrink)))
		var g := PackedFloat32Array()
		g.resize(n)
		for i in now.size():
			var l: Array = levels[_part[i]]
			var contrast: float = l[1] - l[0]
			if now[i] < 0.0 or contrast < MIN_CONTRAST:
				continue
			var r: float = (now[i] - l[_white[i]]) / contrast
			var weight := 20.0 / (1.0 + (r / 0.25) * (r / 0.25))   # hands and reflections count little
			var valid := true
			for k in n:
				var s: float = slopes[k][i]
				if s < 0.0:
					valid = false
					break
				g[k] = (s - now[i]) / contrast / STEPS[k]
			if not valid:
				continue
			for k in n:
				var gw := g[k] * weight
				b[k] -= gw * r
				var row: Array = a[k]
				for m in range(k, n):
					row[m] += gw * g[m]
	for k in n:
		for m in k:
			a[k][m] = a[m][k]
	var step := _solve(a, b)
	if step.is_empty():
		return 0.0
	var shift := Vector3(step[0], step[1], step[2]).length()
	var brake := minf(1.0, 0.012 / maxf(shift, 1e-6))
	for i in n:
		q[i] += step[i] * brake
	return shift


## Edges between light and dark as seen by one camera: [point, direction to the dark side, ...].
static func _edges(at: Transform3D, cam: Dictionary, half: float) -> Array:
	var eye: Vector3 = at.affine_inverse() * (cam["at"] as Transform3D).origin
	var w := PianoKeyboard.nominal_width()
	var top := PianoKeyboard.WHITE_HEIGHT
	var points := PackedVector3Array()
	var dark := PackedVector3Array()
	var kind := PackedFloat32Array()   # how the point moves when the black keys are wider
	for n in range(PianoKeyboard.lowest, PianoKeyboard.highest + 1):
		if not PianoKeyboard.is_black(n):
			continue
		var x := PianoKeyboard.key_center_x(n) - w / 2.0
		for side: float in [-1.0, 1.0]:
			# On the side facing the camera the foot of the key is visible, on the other its top.
			var y := top if (eye.x - x) * side > 0.0 else top + PianoKeyboard.BLACK_HEIGHT
			for z: float in [-0.125, -0.113, -0.101, -0.089, -0.077, -0.067]:
				points.append(Vector3(x + side * half, y, z))
				dark.append(Vector3(-side, 0, 0))
				kind.append(side)
	var fx := -w / 2.0 + 0.006
	while fx < w / 2.0 - 0.004:
		points.append(Vector3(fx, top, 0.0))   # front edge of the white keys
		dark.append(Vector3(0, 0, 1))
		kind.append(0.0)
		fx += 0.006
	for z in 20:
		for side: float in [-1.0, 1.0]:   # both ends of the keyboard
			points.append(Vector3(side * w / 2.0, top, -0.006 - z * 0.0065))
			dark.append(Vector3(side, 0, 0))
			kind.append(0.0)
	return [points, dark, kind]


## Looks for every edge near the place where it should be and moves the keyboard to
## the edges found. Returns [half width of the black keys, movement (m), error (pixels)].
static func _improve_edges(data: Array, guess: Transform3D, q: Array, half: float, reach: float) -> Array:
	var n := STEPS.size() + 1
	var a := []
	var b := []
	for i in n:
		var row := []
		row.resize(n)
		row.fill(0.0)
		var spread: float = SPREAD[i] if i < n - 1 else 0.0015
		row[i] = 1.0 / (spread * spread)
		a.append(row)
		b.append(-row[i] * ((half - 0.0055) if i == n - 1 else q[i] - (1.0 if i == 6 else 0.0)))
	var errors := PackedFloat32Array()
	for d: Array in data:
		var at := _moved(guess, q)
		var e := _edges(at, d[3], half)
		var count: int = e[0].size()
		var xy := project(e[0], at, d[3])
		var ahead := PackedVector3Array()
		for i in count:
			ahead.append(e[0][i] + e[1][i] * 0.002)
		var to := project(ahead, at, d[3])
		# Grey values on a line across every edge, half a pixel apart.
		var steps := int(reach * 2.0) * 2 + 1
		var line := PackedFloat32Array()
		line.resize(count * steps * 2)
		var normal := PackedVector2Array()
		for i in count:
			var from := Vector2(xy[i * 2], xy[i * 2 + 1])
			var dir := (Vector2(to[i * 2], to[i * 2 + 1]) - from).normalized()
			normal.append(dir)
			for k in steps:
				var p := from + dir * (k - (steps - 1) / 2) * 0.5
				line[(i * steps + k) * 2] = p.x
				line[(i * steps + k) * 2 + 1] = p.y
		var grey := _sample(d[0], d[1], d[2], line)
		var moved := []
		for k in n:
			var at2 := at
			var pts: PackedVector3Array = e[0]
			if k < n - 1:
				var q2 := q.duplicate()
				q2[k] += STEPS[k]
				at2 = _moved(guess, q2)
			else:
				pts = pts.duplicate()
				for i in count:
					pts[i].x += e[2][i] * 0.001
			moved.append(project(pts, at2, d[3]))
		var g := PackedFloat32Array()
		g.resize(n)
		for i in count:
			var o := i * steps
			var best := 0.0
			var best_k := -1
			for k in range(2, steps - 2):
				if grey[o + k - 2] < 0.0 or grey[o + k + 2] < 0.0:
					continue
				var drop := grey[o + k - 2] - grey[o + k + 2]
				if drop > best:
					best = drop
					best_k = k
			if best < MIN_CONTRAST or best_k < 3 or best_k > steps - 4:
				continue
			var before := grey[o + best_k - 3] - grey[o + best_k + 1]
			var after := grey[o + best_k - 1] - grey[o + best_k + 3]
			var bend := before - 2.0 * best + after
			var peak := best_k + (clampf(0.5 * (before - after) / bend, -0.5, 0.5) if bend < -0.01 else 0.0)
			var dist := (peak - (steps - 1) / 2) * 0.5
			errors.append(absf(dist))
			var weight := 4.0 / (1.0 + dist * dist)
			for k in n:
				var m: PackedFloat32Array = moved[k]
				g[k] = ((m[i * 2] - xy[i * 2]) * normal[i].x + (m[i * 2 + 1] - xy[i * 2 + 1]) * normal[i].y) / (STEPS[k] if k < n - 1 else 0.001)
			for k in n:
				var gw := g[k] * weight
				b[k] += gw * dist
				var row: Array = a[k]
				for m in range(k, n):
					row[m] += gw * g[m]
	for k in n:
		for m in k:
			a[k][m] = a[m][k]
	var step := _solve(a, b)
	if step.is_empty() or errors.is_empty():
		return [half, 0.0, INF]
	for i in n - 1:
		q[i] += step[i]
	errors.sort()
	return [half + step[n - 1], Vector3(step[0], step[1], step[2]).length(), errors[errors.size() / 2]]


static func _solve(a: Array, b: Array) -> Array:
	var n := b.size()
	for i in n:
		var p := i
		for r in range(i + 1, n):
			if absf(a[r][i]) > absf(a[p][i]):
				p = r
		if absf(a[p][i]) < 1e-12:
			return []
		var row: Array = a[p]
		a[p] = a[i]
		a[i] = row
		var v: float = b[p]
		b[p] = b[i]
		b[i] = v
		for r in range(i + 1, n):
			var f: float = a[r][i] / a[i][i]
			for c in range(i, n):
				a[r][c] -= f * a[i][c]
			b[r] -= f * b[i]
	var x := []
	x.resize(n)
	for i in range(n - 1, -1, -1):
		var s: float = b[i]
		for c in range(i + 1, n):
			s -= a[i][c] * x[c]
		x[i] = s / a[i][i]
	return x
