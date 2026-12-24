class_name PianoDevices
extends RefCounted
## What KeySight knows about a connected piano: how many keys it has and whether it
## makes a sound itself. Asked once per device and then remembered.

const FILE := "user://pianos.cfg"
## Part of the MIDI name -> what is known. Add yours here when it works.
const KNOWN := {
	"SL STUDIO": {"title": "StudioLogic SL88 Studio", "low": 21, "high": 108, "own_sound": false},
}


## "SL STUDIO MIDI 1" and "SL STUDIO" are the same piano.
static func id_of(device: String) -> String:
	var rx := RegEx.create_from_string("(?i)\\s+(midi|port)\\s*\\d*$")
	var id := rx.sub(device.strip_edges(), "").strip_edges()
	return id if id != "" else device


## {"title", "low", "high", "own_sound", "confirmed"}; {} when it is new.
static func profile(device: String, file := FILE) -> Dictionary:
	var id := id_of(device)
	var cfg := ConfigFile.new()
	if cfg.load(file) == OK and cfg.has_section(id):
		return {"title": cfg.get_value(id, "title", id), "low": cfg.get_value(id, "low", 21), "high": cfg.get_value(id, "high", 108),
			"own_sound": cfg.get_value(id, "own_sound", false), "confirmed": true}
	for part: String in KNOWN:
		if part in device.to_upper():
			var p: Dictionary = KNOWN[part].duplicate()
			p["confirmed"] = false
			return p
	return {}


static func save(device: String, p: Dictionary, file := FILE) -> void:
	var cfg := ConfigFile.new()
	cfg.load(file)
	for k: String in ["title", "low", "high", "own_sound"]:
		cfg.set_value(id_of(device), k, p[k])
	cfg.save(file)


## A keyboard begins and ends with a white key and has at least two octaves.
static func plausible(low: int, high: int) -> bool:
	return high - low >= 24 and not PianoKeyboard.is_black(low) and not PianoKeyboard.is_black(high)
