class_name FingerNumbers
extends Node3D
## The finger number (1 = thumb), see Fingering: on the falling notes or on the keys.

enum { OFF, FALLING, KEYS }
const NAMES := ["Off", "Falling notes", "On the keys"]
const KEYS_AHEAD := 1.0       # s before a note that its number shows on the key

const LABELS := 28

var keyboard: PianoKeyboard
var highway: NoteHighway
var on_keys := false:
	set(v):
		on_keys = v
		for l in _labels:
			l.rotation = Vector3(-1.1 if v else 0.0, 0, 0)   # leaning towards the player
			l.pixel_size = 0.0003 if v else 0.00024
			l.modulate.a = 1.0
			l.outline_modulate.a = 0.9
var _labels: Array[Label3D] = []
var _notes: Array = []
var _tasks: Array[int] = []
var _song := 0                # which song the running calculation belongs to


func _init(k: PianoKeyboard, h: NoteHighway) -> void:
	keyboard = k
	highway = h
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


## The search takes a moment for long songs, so it runs beside the game.
func set_notes(notes: Array) -> void:
	_tasks = _tasks.filter(func(id: int) -> bool:   # finished ones have to be collected
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			return false
		return true)
	_song += 1
	_notes = notes
	var song := _song
	var copy := []
	for n: Dictionary in notes:
		copy.append({"pitch": n["pitch"], "start": n["start"], "end": n["end"], "hand": n["hand"]})
	_tasks.append(WorkerThreadPool.add_task(func() -> void:
		if song == _song:   # not when another song was chosen in the meantime
			_apply.call_deferred(Fingering.compute(copy), song)))


## Waits for running calculations (needed before quitting).
func finish() -> void:
	_song += 1
	for id in _tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	_tasks.clear()


func _exit_tree() -> void:
	finish()


func _apply(fingers: PackedInt32Array, song: int) -> void:
	if song != _song or fingers.size() != _notes.size():
		return
	for i in _notes.size():
		_notes[i]["finger"] = fingers[i]


## `cursor`: index of the first note that can still be visible.
func update(t: float, cursor: int) -> void:
	var used := _update_keys(t, cursor) if on_keys else _update_falling(t, cursor)
	for j in range(used, LABELS):
		_labels[j].visible = false


## The next note of every key that is due soon; what comes after the next chord is fainter.
func _update_keys(t: float, cursor: int) -> int:
	var used := 0
	var taken := {}
	var first := INF
	for i in range(cursor, _notes.size()):
		var n: Dictionary = _notes[i]
		if n["start"] > t + KEYS_AHEAD or used >= LABELS:
			break
		if n.get("finger", 0) == 0 or n["start"] < t - 0.25 or n["state"] != NoteHighway.PENDING or taken.has(n["pitch"]):
			continue
		taken[n["pitch"]] = true
		first = minf(first, n["start"])
		var l := _labels[used]
		used += 1
		var alpha := 1.0 if n["start"] <= first + PracticeSession.CHORD_WINDOW else 0.45
		l.visible = true
		l.text = str(n["finger"])
		l.modulate.a = alpha
		l.outline_modulate.a = 0.9 * alpha
		l.position = key_spot(n["pitch"])
	return used


## Where the number stands on a key: where the finger goes.
func key_spot(pitch: int) -> Vector3:
	var z := -(PianoKeyboard.WHITE_LENGTH - PianoKeyboard.BLACK_LENGTH + 0.016) if PianoKeyboard.is_black(pitch) else -0.026
	return Vector3(keyboard.local_x(pitch), PianoKeyboard.key_top_y(pitch) + 0.010, z)


func _update_falling(t: float, cursor: int) -> int:
	var used := 0
	var ahead := highway.max_height / NoteHighway.FALL_SPEED - 0.1
	var i := cursor
	while highway.visible and i < _notes.size() and used < LABELS and _notes[i]["start"] < t + ahead:
		var n: Dictionary = _notes[i]
		i += 1
		if n.get("finger", 0) == 0 or n["start"] < t - 0.05 or n["state"] != NoteHighway.PENDING:
			continue
		var l := _labels[used]
		used += 1
		l.visible = true
		l.text = str(n["finger"])
		l.position = Vector3(keyboard.local_x(n["pitch"]), highway._base_y + 0.014 + maxf(0.0, n["start"] - t) * NoteHighway.FALL_SPEED, highway._plane_z + 0.006)
	return used
