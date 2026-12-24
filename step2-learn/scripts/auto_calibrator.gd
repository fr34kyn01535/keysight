class_name AutoCalibrator
extends RefCounted
## Automatic calibration: you press a few real keys with the yellow dot of a
## controller. MIDI tells us exactly which key it was, so every pair
## (key, position of the dot) is a measuring point. A least-squares
## line through those points puts the virtual keyboard exactly over
## the 88 real keys, including the width (scale) of your piano.

const DEPTH_WHITE := 0.020   # m: the dot presses ~2 cm behind the front edge of a white key
const DEPTH_BLACK := 0.075   # m: same for a black key (which starts 5.5 cm further back)
const BALL_BELOW_TOP := 0.004   # m: centre of the dot relative to the top of the key at rest (key is pressed)
const MAX_RESIDUAL := 0.020
const MIN_SPAN := 0.30       # m: points must be at least this far apart
const MAX_SCALE_DEV := 0.05  # at most 5% off from 23.5 mm per white key
const DEBOUNCE := 0.40       # s
const CHORD_REJECT := 0.08   # s: two key presses this close together = ambiguous

var samples: Array = []      # [{note, p: Vector3, msec}]
var last_fit := {}
var rejected := 0


func reset() -> void:
	samples.clear()
	last_fit = {}
	rejected = 0


## Adds a measuring point. Returns a short explanation.
func add_sample(note: int, p: Vector3) -> String:
	var now := Time.get_ticks_msec()
	if not samples.is_empty():
		var last: Dictionary = samples[-1]
		var dt: float = (now - last["msec"]) / 1000.0
		if dt < CHORD_REJECT and last["note"] != note:
			samples.pop_back()
			rejected += 1
			return tr("Two keys at once: both points ignored. Press one key at a time.")
		if dt < DEBOUNCE and last["note"] == note:
			return ""
	# Same key again: replace the old point.
	for i in range(samples.size() - 1, -1, -1):
		if samples[i]["note"] == note:
			samples.remove_at(i)
	# Far from the current line (e.g. elbow on the keys)? Then ignore it.
	if last_fit.get("ok", false):
		var pred: Vector3 = predict(note)
		if pred.distance_to(p) > 0.15:
			rejected += 1
			return tr("Point %s is %.0f cm off from where it was expected and was ignored.") % [
				MidiMonitor.note_name(note), pred.distance_to(p) * 100.0]
	samples.append({"note": note, "p": p, "msec": now})
	last_fit = fit()
	return status_text()


func status_text() -> String:
	var n := samples.size()
	if n == 0:
		return tr("Press a white key at the far left with the yellow dot, close to the front edge.")
	if not last_fit.get("ok", false):
		return tr("%d point(s). %s") % [n, last_fit.get("why", tr("Press another key, far from the last one."))]
	return tr("%d points, fit %.1f mm, width %.1f cm (scale %.3f). A few more keys spread out will be more accurate; trigger = done.") % [
		n, last_fit["rms"] * 1000.0, last_fit["width"] * 100.0, last_fit["scale"]]


## Predicted position of the dot for a key (according to the current fit).
func predict(note: int) -> Vector3:
	if not last_fit.get("ok", false):
		return Vector3.ZERO
	var kx := PianoKeyboard.key_center_x(note)
	var front: Vector3 = last_fit["left"] + last_fit["d"] * kx
	var depth := DEPTH_BLACK if PianoKeyboard.is_black(note) else DEPTH_WHITE
	return front - last_fit["z"] * depth + Vector3.UP * (PianoKeyboard.key_top_y(note) - BALL_BELOW_TOP)


static func _line_fit(xs: Array[float], ps: Array[Vector3]) -> Array:
	var n := xs.size()
	var mx := 0.0
	var mp := Vector3.ZERO
	for i in n:
		mx += xs[i]
		mp += ps[i]
	mx /= n
	mp /= n
	var sxx := 0.0
	var sxp := Vector3.ZERO
	for i in n:
		sxx += (xs[i] - mx) * (xs[i] - mx)
		sxp += (ps[i] - mp) * (xs[i] - mx)
	if sxx < 1e-9:
		return []
	var d := sxp / sxx
	return [mp - d * mx, d]   # p(x) = a + d*x


func fit() -> Dictionary:
	var use := samples.duplicate()
	var dropped := 0
	while true:
		var r := _fit_once(use)
		if not r.get("ok_shape", false):
			return r
		# Remove outliers (only if there are enough points).
		if r["max_res"] > MAX_RESIDUAL and use.size() >= 4:
			use.remove_at(r["worst"])
			dropped += 1
			continue
		r["dropped"] = dropped
		var ok := true
		var why := ""
		if r["span"] < MIN_SPAN:
			ok = false
			why = tr("Points are too close together (%.0f cm). Also press a key far over on the other side.") % (r["span"] * 100.0)
		elif absf(r["scale"] - 1.0) > MAX_SCALE_DEV:
			ok = false
			why = tr("The width is off (scale %.2f). Press exactly with the yellow dot, one key at a time.") % r["scale"]
		elif r["max_res"] > MAX_RESIDUAL:
			ok = false
			why = tr("Points don't fit one line well (%.0f mm). Press a few more keys.") % (r["max_res"] * 1000.0)
		r["ok"] = ok
		r["why"] = why
		return r
	return {}


func _fit_once(use: Array) -> Dictionary:
	var notes_seen := {}
	for s in use:
		notes_seen[s["note"]] = true
	if notes_seen.size() < 2:
		return {"ok": false, "ok_shape": false, "why": tr("Press another key, far from the last one.")}
	var xs: Array[float] = []
	var ps: Array[Vector3] = []
	for s in use:
		xs.append(PianoKeyboard.key_center_x(s["note"]))
		ps.append(s["p"])
	var l := _line_fit(xs, ps)
	if l.is_empty():
		return {"ok": false, "ok_shape": false, "why": tr("Press another key, far from the last one.")}
	var d: Vector3 = l[1]
	var dh := Vector3(d.x, 0, d.z)
	var scale := dh.length()
	if scale < 1e-4:
		return {"ok": false, "ok_shape": false, "why": tr("Can't determine the direction.")}
	var xdir := dh / scale
	var zdir := xdir.cross(Vector3.UP).normalized()   # towards the player
	# Shift every point to the front edge and to the bottom of the keyboard.
	var qs: Array[Vector3] = []
	for i in use.size():
		var note: int = use[i]["note"]
		var depth := DEPTH_BLACK if PianoKeyboard.is_black(note) else DEPTH_WHITE
		var q: Vector3 = ps[i] + zdir * depth
		q.y = ps[i].y + BALL_BELOW_TOP - PianoKeyboard.key_top_y(note)
		qs.append(q)
	var l2 := _line_fit(xs, qs)
	var a: Vector3 = l2[0]
	var d2: Vector3 = l2[1]
	# Keep horizontal: height = average.
	var my := 0.0
	for q in qs:
		my += q.y
	my /= qs.size()
	var d2h := Vector3(d2.x, 0, d2.z)
	var x_min := xs.min() as float
	var x_max := xs.max() as float
	var mx := 0.0
	for x in xs:
		mx += x
	mx /= xs.size()
	# Line through the mean point with a horizontal direction.
	var mid_q := Vector3.ZERO
	for q in qs:
		mid_q += q
	mid_q /= qs.size()
	var left := Vector3(mid_q.x, my, mid_q.z) - d2h * mx
	# Residuals relative to the horizontal line.
	var max_res := 0.0
	var worst := 0
	var ss := 0.0
	for i in qs.size():
		var pred := left + d2h * xs[i]
		var res := pred.distance_to(Vector3(qs[i].x, qs[i].y, qs[i].z))
		ss += res * res
		if res > max_res:
			max_res = res
			worst = i
	var width := PianoKeyboard.nominal_width() * d2h.length()
	return {
		"ok_shape": true, "left": left, "d": d2h, "z": zdir,
		"right": left + d2h * PianoKeyboard.nominal_width(),
		"scale": d2h.length(), "width": width,
		"rms": sqrt(ss / qs.size()), "max_res": max_res, "worst": worst,
		"span": (x_max - x_min) * d2h.length(), "n": use.size(),
	}
