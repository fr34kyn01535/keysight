class_name FingerNumbers
extends Node3D
## The finger number (1 = thumb) on every falling note, see Fingering.

const LABELS := 28

var keyboard: PianoKeyboard
var highway: NoteHighway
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
	for j in range(used, LABELS):
		_labels[j].visible = false
