class_name PianoSound
extends Node
## Plays the piano for keyboards that make no sound themselves (MIDI
## controllers). The samples are <MIDI note>_<velocity>.oga files (Ogg Vorbis;
## Godot would try to import .ogg): Salamander
## Grand Piano V3 by Alexander Holm, CC BY 3.0, see piano/LICENSE.txt.
## A folder piano/ next to the app replaces them.

const VOICES := 64
const RELEASE_DB_PER_S := 200.0     # damper: a released key fades out in about 0.25 s
const SILENT_DB := -60.0

## Names of MIDI controllers without their own sound: sound is on by default.
const SILENT_KEYBOARDS := ["SL STUDIO"]

## Every note that sounds, also for a phone that plays them; own = pressed on the piano. Velocity 0 ends it.
signal struck(note: int, velocity: int, own: bool)
signal silenced

## The headset itself makes the sound.
var here := true:
	set(v):
		here = v
		if not v:
			_damp()

var files := {}         # note -> {velocity: path}

var enabled := false:
	set(v):
		enabled = v
		if not v:
			stop_all()

## 0..1, for the whole piano.
var volume := 1.0:
	set(v):
		volume = clampf(snappedf(v, 0.1), 0.1, 1.0)
		var bus := AudioServer.get_bus_index("Piano")
		if bus >= 0:
			AudioServer.set_bus_volume_db(bus, linear_to_db(volume))

var _samples := {}      # note -> {velocity: AudioStream}
var _velocities := {}   # note -> sorted velocities
var _voices: Array = [] # [{id, note, db, held}]
var _sustain := false
var _player: AudioStreamPlayer
var _poly: AudioStreamPlaybackPolyphonic


## Loads the first folder that has samples. Returns their number.
func load_samples(dirs: Array) -> int:
	var count := 0
	for dir: String in dirs:
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for f in DirAccess.get_files_at(dir):
			var parts := f.get_basename().split("_")
			if f.get_extension() not in ["oga", "ogg"] or parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
				continue
			var stream := AudioStreamOggVorbis.load_from_file(dir.path_join(f))
			if stream:
				_samples.get_or_add(int(parts[0]), {})[int(parts[1])] = stream
				files.get_or_add(int(parts[0]), {})[int(parts[1])] = dir.path_join(f)
				count += 1
		if count > 0:
			break
	for n in _samples:
		var v: Array = _samples[n].keys()
		v.sort()
		_velocities[n] = v
	if count > 0 and is_inside_tree():
		# Many notes at once must not clip.
		var bus := AudioServer.bus_count
		AudioServer.add_bus()
		AudioServer.set_bus_name(bus, "Piano")
		AudioServer.add_bus_effect(bus, AudioEffectHardLimiter.new())
		var s := AudioStreamPolyphonic.new()
		s.polyphony = VOICES
		_player = AudioStreamPlayer.new()
		_player.stream = s
		_player.bus = "Piano"
		add_child(_player)
		_player.play()
		_poly = _player.get_stream_playback()
	return count


static func needs_sound(devices: PackedStringArray) -> bool:
	for d in devices:
		for s: String in SILENT_KEYBOARDS:
			if s in d.to_upper():
				return true
	return false


func available() -> bool:
	return _poly != null


## Nearest sample for a key: {note, velocity, pitch, db}.
func pick(note: int, velocity: int) -> Dictionary:
	var best := -1
	for n: int in _samples:
		if best < 0 or absi(n - note) < absi(best - note):
			best = n
	var layer: int = _velocities[best][0]
	for v: int in _velocities[best]:
		if absi(v - velocity) < absi(layer - velocity):
			layer = v
	return {"note": best, "velocity": layer, "pitch": pow(2.0, (note - best) / 12.0),
		"db": 24.0 * log(float(velocity) / layer) / log(10.0)}


func note_on(note: int, velocity: int, _channel := 0) -> void:
	if enabled:
		struck.emit(note, velocity, true)
		_strike(note, velocity)


## Plays a note even when the sound of your own keys is off.
func play(note: int, velocity: int) -> void:
	struck.emit(note, velocity, false)
	_strike(note, velocity)


func _strike(note: int, velocity: int) -> void:
	if not here or not available():
		return
	for v in _voices:
		if v["note"] == note:
			v["held"] = false
			v["damped"] = true   # the hammer strikes the same string again
	var p := pick(note, velocity)
	var id := _poly.play_stream(_samples[p["note"]][p["velocity"]], 0.0, p["db"], p["pitch"])
	if id != AudioStreamPlaybackPolyphonic.INVALID_ID:
		_voices.append({"id": id, "note": note, "db": p["db"], "held": true, "damped": false})


## Without a channel: a note of the app.
func note_off(note: int, channel := -1) -> void:
	struck.emit(note, 0, channel >= 0)
	for v in _voices:
		if v["note"] == note:
			v["held"] = false


func control_change(controller: int, value: int, _channel := 0) -> void:
	if controller == 64:
		_sustain = value >= 64


func stop_all() -> void:
	silenced.emit()
	_damp()


func _damp() -> void:
	for v in _voices:
		v["held"] = false
		v["damped"] = true


func _process(delta: float) -> void:
	for i in range(_voices.size() - 1, -1, -1):
		var v: Dictionary = _voices[i]
		if not _poly.is_stream_playing(v["id"]):
			_voices.remove_at(i)
		elif not v["held"] and (v["damped"] or (not _sustain and v["note"] < 90)):   # the highest strings have no dampers
			v["db"] -= RELEASE_DB_PER_S * delta
			if v["db"] < SILENT_DB:
				_poly.stop_stream(v["id"])
				_voices.remove_at(i)
			else:
				_poly.set_stream_volume(v["id"], v["db"])
