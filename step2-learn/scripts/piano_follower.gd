class_name PianoFollower
extends Node
## Keeps the virtual keys on the real ones: looks at the piano through the headset's
## cameras every few seconds and corrects a shift. Everything slow runs in a thread.
##
## The keys go where the cameras see them; the calibration is only the first guess.
## One look can be off by some millimetres, so several looks are combined.

signal moved(to: Transform3D)     # where the piano is
signal found(at: Transform3D)     # seen for the first time since the start or lost()
signal state_changed

const EVERY := 1.0                # s between two looks
const STILL_TIME := 100           # ms the head must have been (almost) still before a picture
const STILL_SHIFT := 0.006        # m
const STILL_TURN := 0.012         # rad
const AGREE := 0.010              # m between looks that count as the same place
const SEARCH_AFTER := 20000       # ms without the piano until the wide search
const SEARCH_EVERY := 15000       # ms
const LOOKS := 8                  # so many are combined
const FAR := 0.020                # m: the keys are plainly not on the piano
const FAR_LOOKS := 3              # so many in a row that agree move them, whatever was seen before
const MISSED_AFTER := 8000        # ms: missed so long though it was known, look around for it
const IGNORE := 0.001             # m: not worth moving for

enum { OFF, STARTING, NEEDS_PERMISSION, WAITING, RUNNING, FAILED }

var state := OFF
var why := ""
var log_line := Callable()
var head := Callable()            # -> Transform3D of the head in the room
var keys := Callable()            # -> Transform3D of the virtual keyboard, INF origin: not now
var last_shift := 0.0             # m, the latest correction
var cameras := HeadsetCameras.new()

var _thread: Thread
var _done := false
var _result: Variant
var _next := Callable()
var _wait := 0.0
var _poses: Array = []            # [msec, Transform3D]
var _asked := 0
var _seen_at := -1000000          # ms, when the piano was last found
var _searched_at := -1000000      # ms, the last wide search
var _misses := 0
var _searching := false           # the pictures are being looked through
var _search_from := 0             # ms
var _moved_at := -1000000         # ms, when the head last moved, for progress()
var _logged_at := -1000000
var lost_at := -1000000           # ms, see lost()
var _far: Array = []              # the latest looks with both cameras that see the piano elsewhere
var _far_at := -1000000           # ms
var sure := false                 # seen since the start or lost()
## Where the piano usually is from a player's head; the search begins there.
var usual := Transform3D(Basis.IDENTITY, Vector3(0, -0.45, -0.28))

var _latest := {}                 # the newest look with its pictures, only in memory
var _looks: Array = []            # places measured last, newest at the end


func start() -> void:
	if state in [OFF, FAILED, NEEDS_PERMISSION] and _thread == null:
		_set_state(STARTING)
		_run(cameras.start, _started)


func stop() -> void:
	_set_state(OFF)
	_latest = {}
	cameras.stop()   # also ends a thread that waits for pictures


## The place may be completely wrong (headset put on again, new calibration): search again.
func lost() -> void:
	sure = false
	lost_at = Time.get_ticks_msec()
	_far.clear()
	_looks.clear()
	_seen_at = -1000000
	_searched_at = -1000000
	_misses = 0
	_wait = 0.0
	last_shift = 0.0


func install(password: String, done: Callable) -> void:
	if _thread == null:
		_run(HeadsetCameras.install.bind(password), done)


func _exit_tree() -> void:
	cameras.stop()
	if _thread:
		_thread.wait_to_finish()


func _set_state(s: int, reason := "") -> void:
	why = reason
	if s != state:
		state = s
		if log_line.is_valid():
			log_line.call("[follow] %s %s" % [["off", "starting", "needs permission", "waiting for a look", "running", "failed:"][s], reason])
		state_changed.emit()


func _run(work: Callable, then: Callable) -> void:
	_done = false
	_next = then
	_thread = Thread.new()
	_thread.start(func() -> void:
		_result = work.call()
		_done = true)


func _started(result: int) -> void:
	if state == OFF:
		cameras.stop()
	else:
		_set_state([WAITING, NEEDS_PERMISSION, FAILED][result], cameras.why if result == HeadsetCameras.FAILED else "")


func _process(delta: float) -> void:
	if _thread and _done:
		_thread.wait_to_finish()
		_thread = null
		_next.call(_result)
	if state not in [WAITING, RUNNING]:
		return
	var now := Time.get_ticks_msec()
	_poses.append([now, head.call()])
	while _poses.size() > 2 and now - _poses[0][0] > 1500:
		_poses.pop_front()
	_wait -= delta
	if _wait <= 0.0 and _thread == null and (keys.call() as Transform3D).origin.is_finite() and _still_since(now - STILL_TIME):
		_wait = EVERY
		_asked = now
		_searching = false
		_run(cameras.take, _taken)


func _still_since(msec: int) -> bool:
	if _poses.is_empty() or _poses[0][0] > msec:
		return false
	var last: Transform3D = _poses[-1][1]
	for p: Array in _poses:
		if p[0] >= msec and not is_still(p[1], last):
			return false
	return true


static func is_still(a: Transform3D, b: Transform3D) -> bool:
	return a.origin.distance_to(b.origin) < STILL_SHIFT and a.basis.get_rotation_quaternion().angle_to(b.basis.get_rotation_quaternion()) < STILL_TURN


func _taken(pictures: Array) -> void:
	if state == OFF:
		return
	if pictures.is_empty():
		if cameras._pipe == null:   # the tracking service restarted: begin again
			_set_state(FAILED, "cameras stopped")
			get_tree().create_timer(10.0).timeout.connect(func() -> void:
				if state == FAILED:
					start())
		return
	# The pictures and the pose only belong together when the head didn't move.
	var keys_now: Transform3D = keys.call()
	if not _still_since(_asked - STILL_TIME) or not keys_now.origin.is_finite():
		_wait = 0.5
		return
	var at := _pose_at(_asked + 70)   # the middle of the time the pictures come from
	_latest = {"keys": keys_now.orthonormalized(), "head": at}
	var cams := cameras.cams.map(func(c: Dictionary) -> Dictionary: return {"lens": c["lens"], "at": at * (c["on_head"] as Transform3D)})
	var guess := keys_now.orthonormalized()
	var now := Time.get_ticks_msec()
	_searching = true
	_search_from = now
	if not _looks.is_empty() and now - _seen_at < SEARCH_AFTER:
		guess = _looks[-1]
	if _misses >= (4 if sure else 1) and now - _seen_at > (MISSED_AFTER if sure else SEARCH_AFTER) and now - _searched_at > (SEARCH_EVERY if sure else 2000):
		_searched_at = now
		var guesses := [level(at) * usual]
		if sure:
			guesses.append(guess)
		_run(KeyboardFinder.search.bind(pictures, cams, guesses), _found)
	else:
		_run(KeyboardFinder.find.bind(pictures, cams, guess), _found)


## The cameras see the piano somewhere else than the keys are. Known from the first such look,
## the keys move when more of them agree.
func far_off() -> bool:
	return sure and not _far.is_empty() and Time.get_ticks_msec() - _far_at < 8000


## Takes note of a look; true when the piano has certainly been moved.
func _is_far(at: Transform3D, keys_now: Transform3D) -> bool:
	if ends_apart(at, keys_now) < FAR:
		_far.clear()
		return false
	if not _far.is_empty() and ends_apart(at, _far[-1]) > AGREE:
		_far.clear()
	_far.append(at)
	_far_at = Time.get_ticks_msec()
	if log_line.is_valid() and _far.size() == 1:
		log_line.call("[follow] the keys look %.0f mm off, looking again" % (ends_apart(at, keys_now) * 1000.0))
	return _far.size() >= FAR_LOOKS


## How far the first search is, 0..1, and what the player should know or do: [value, text, waits for them].
func progress() -> Array:
	var now := Time.get_ticks_msec()
	if state == STARTING:
		return [0.05, "The cameras are starting.", false]
	var value := 0.1 if _looks.is_empty() else 0.55     # two looks that agree are needed
	if far_off():
		value = 0.1 + 0.8 * _far.size() / FAR_LOOKS
	if _thread != null and _searching:
		value += (0.2 if far_off() else 0.4) * (1.0 - exp((_search_from - now) / 2500.0))
		return [value, "Searching the picture for your piano ...", false]
	if not _still_since(now - STILL_TIME):
		_moved_at = now
	if now - _moved_at < 500:                           # no flicker
		return [value, "Keep your head still, just for a moment.", true]
	if _misses > 0:
		return [value, "Not found yet. Look at the middle of the keys, from about where you sit to play.", true]
	return [value + 0.05, "Good, stay like that ...", false]


func _pose_at(msec: int) -> Transform3D:
	for p: Array in _poses:
		if p[0] >= msec:
			return p[1]
	return _poses[-1][1]


func _found(r: Dictionary) -> void:
	if state == OFF:
		return
	if _latest.is_empty():
		return
	_latest["found"] = r
	if log_line.is_valid() and Time.get_ticks_msec() - _logged_at > 5000:
		_logged_at = Time.get_ticks_msec()
		var parts := PackedStringArray()
		for e: Dictionary in r.get("each", []):
			var o := _mm(_latest["keys"], e["at"])
			parts.append("(%.1f %.1f %.1f) %.2f px %s" % [o.x, o.y, o.z, e["edge_error"], e["why"]])
		var h: Transform3D = _latest["head"]
		var turn := h.basis.get_rotation_quaternion()
		var k: Transform3D = _latest["keys"]
		log_line.call("[look] cameras %s; head %.4f %.4f %.4f turn %.5f %.5f %.5f %.5f; keys %.4f %.4f %.4f yaw %.5f" % [" | ".join(parts),
			h.origin.x, h.origin.y, h.origin.z, turn.x, turn.y, turn.z, turn.w, k.origin.x, k.origin.y, k.origin.z, k.basis.get_euler().y])
	# One camera close above a part of the keys can take the wrong edge for the front one. Moving
	# the keys far takes both cameras.
	if r["ok"] and sure and r["cameras"] < 2 and ends_apart((_latest["keys"] as Transform3D), level(r["at"])) > AGREE:
		return
	_misses = 0 if r["ok"] else _misses + 1
	if not r["ok"]:
		if r["why"] != why and log_line.is_valid():
			log_line.call("[follow] not used: %s" % r["why"])
		why = r["why"]
		return
	if Time.get_ticks_msec() - _seen_at > SEARCH_AFTER:
		_looks.clear()   # too old to compare with
	_seen_at = Time.get_ticks_msec()
	_looks.append(level(r["at"]))
	if _looks.size() > LOOKS:
		_looks.pop_front()
	var keys_now: Transform3D = keys.call()
	if not keys_now.origin.is_finite():
		_looks.clear()   # being calibrated right now
		return
	keys_now = keys_now.orthonormalized()
	if sure and r["cameras"] == 2:
		if _is_far(_looks[-1], keys_now):
			_looks = _far.duplicate()     # where it was before doesn't count any more
			_far.clear()
		elif not _far.is_empty():
			_wait = 0.1
	why = ""
	_set_state(RUNNING)
	var to := combine(_looks)
	if not to.origin.is_finite():
		_wait = 0.7   # look again soon
		return
	var from_head := level(_latest["head"]).affine_inverse() * to
	if from_head.origin.distance_to(usual.origin) < 0.25 and absf(from_head.basis.get_euler().y) < 0.4:
		usual = usual.interpolate_with(from_head, 0.1)
	if not sure:
		sure = true
		if log_line.is_valid():
			log_line.call("[follow] piano found, %.0f mm from where it was" % (ends_apart(keys_now, to) * 1000.0))
		found.emit(to)
		return
	var by := ends_apart(keys_now, to)
	if by > IGNORE:
		last_shift = by
		if log_line.is_valid() and by > 0.003:
			log_line.call("[follow] corrected by %.1f mm" % (by * 1000.0))
		moved.emit(to)


## Millimetres along the keys, up and forward.
static func _mm(from: Transform3D, to: Transform3D) -> Vector3:
	return from.affine_inverse() * to.origin * 1000.0


## The latest camera pictures side by side: green = the virtual keys, red = the keys
## as found. null when there is none yet.
func picture() -> Image:
	var r: Dictionary = _latest.get("found", {})
	if not r.has("used"):
		return null
	var out := Image.create(1056 * 2, 1024, false, Image.FORMAT_RGB8)
	for i in mini(r["used"].size(), 2):
		var places := [[_latest["keys"], Color.GREEN]]
		if r["each"].size() > i:
			places.push_front([r["each"][i]["at"], Color.RED])
		var img := KeyboardFinder.draw(r["used"][i][0], r["used"][i][1], places)
		out.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(1056 * i, 0))
	return out


## A piano stands level: only its direction and place count.
static func level(at: Transform3D) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, atan2(-at.basis.x.z, at.basis.x.x)), at.origin)


## The middle of the looks that agree with each other; INF while no two of them do.
static func combine(looks: Array) -> Transform3D:
	var best := []
	for a: Transform3D in looks:
		var near := looks.filter(func(b: Transform3D) -> bool: return ends_apart(a, b) < AGREE)
		if near.size() >= best.size():   # the same number: the newer ones
			best = near
	if best.size() < 2:
		return Transform3D(Basis.IDENTITY, Vector3.INF)
	var origin := Vector3.ZERO
	var x := Vector3.ZERO
	for b: Transform3D in best:
		origin += b.origin / best.size()
		x += b.basis.x
	return level(Transform3D(Basis(x.normalized(), Vector3.UP, x.cross(Vector3.UP).normalized()), origin))


## Largest distance between two places of a keyboard, at its ends.
static func ends_apart(a: Transform3D, b: Transform3D) -> float:
	return maxf((a * Vector3(-0.6, 0, 0)).distance_to(b * Vector3(-0.6, 0, 0)), (a * Vector3(0.6, 0, 0)).distance_to(b * Vector3(0.6, 0, 0)))
