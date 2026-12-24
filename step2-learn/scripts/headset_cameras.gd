class_name HeadsetCameras
extends RefCounted
## Pictures of the Steam Frame's tracking cameras, through the small add-on
## camera/keysight_cam.c. It runs only while KeySight uses it and ends with it.
## start(), take() and install() wait for an answer: call them in a thread.

static var PACKED := "res://camera/keysight-cam"
const ADD_ON := "user://camera/keysight-cam"
static var LENSES := "/persist/xrservice.json"     # the headset's own measurements of its cameras
const NAMES := ["slam_right", "slam_left"]    # the two that look down

enum { READY, NEEDS_PERMISSION, FAILED }

var cams: Array = []          # [{"lens": [...], "on_head": Transform3D}]
var why := ""
var _pid := -1
var _pipe: FileAccess


static func available() -> bool:
	return FileAccess.file_exists(LENSES) and FileAccess.file_exists(PACKED)


static func _axes(e: Dictionary, unit: float) -> Transform3D:
	var x := Vector3(e["plus_x"][0], e["plus_x"][1], e["plus_x"][2]).normalized()
	var z := Vector3(e["plus_z"][0], e["plus_z"][1], e["plus_z"][2])
	z = (z - x * x.dot(z)).normalized()
	return Transform3D(Basis(x, z.cross(x), z), Vector3(e["position"][0], e["position"][1], e["position"][2]) * unit)


## The lenses of the cameras and where they sit on the head.
static func read_lenses(measured: Dictionary, device: Dictionary) -> Array:
	var cad: Dictionary = measured["cad"]
	var first := _axes(cad["cameras"][0], 0.001)
	var head := _axes(cad["__head"], 0.001)
	if device.has("cv") and device["cv"].has("cad_from_cal") and device.has("head"):
		first = _axes(device["cv"]["cad_from_cal"], 1.0)
		head = _axes(device["head"], 1.0)
	var out := []
	for wanted: String in NAMES:
		for c: Dictionary in measured["cameras"]:
			if c["sourceCamera"] != wanted:
				continue
			for l: Dictionary in c["intrinsics"]:
				if l["cameraModel"] == "kb":
					out.append({"lens": [l["fx"], l["fy"], l["cx"], l["cy"], l["k1"], l["k2"], l["k3"], l["k4"]],
						"on_head": head.affine_inverse() * first * _axes(c["extrinsics"], 0.001)})
					break
	return out


func _load_lenses() -> bool:
	var measured: Variant = JSON.parse_string(FileAccess.get_file_as_string(LENSES))
	if not measured is Dictionary or not measured.has("cad") or not measured.has("cameras"):
		return false
	var serial := str(measured.get("metadata", {}).get("device_serial", "")).to_lower()
	var device: Variant = null
	var path := OS.get_environment("HOME") + "/.config/openvr/config/cv/%s/config.json" % serial
	if serial != "" and FileAccess.file_exists(path):
		device = JSON.parse_string(FileAccess.get_file_as_string(path))
	cams = read_lenses(measured, device if device is Dictionary else {})
	return cams.size() == NAMES.size()


static func _installed() -> bool:
	return FileAccess.file_exists(ADD_ON) and FileAccess.get_sha256(ADD_ON) == FileAccess.get_sha256(PACKED)


func start() -> int:
	stop()
	if not _load_lenses():
		why = "no camera data"
		return FAILED
	if not _installed():
		return NEEDS_PERMISSION
	var p := OS.execute_with_pipe(ProjectSettings.globalize_path(ADD_ON), [])
	if p.is_empty():
		why = "add-on doesn't start"
		return FAILED
	_pid = p["pid"]
	_pipe = p["stdio"]
	var answer := _read(8)
	var tag := answer.slice(0, 4).get_string_from_ascii()
	if tag == "REDY":
		return READY
	stop()
	why = {"ENOX": "tracking service not found", "ENOB": "no camera buffers"}.get(tag, "add-on stopped")
	return NEEDS_PERMISSION if tag == "EPRM" else FAILED


## A pipe hands over what is there, often just a part.
func _read(count: int) -> PackedByteArray:
	var out := PackedByteArray()
	var end := Time.get_ticks_msec() + 3000
	var pipe := _pipe   # stop() can come from another thread
	while out.size() < count and pipe != null and _pid > 0 and Time.get_ticks_msec() < end:
		var part := pipe.get_buffer(count - out.size())
		if part.is_empty():
			if not OS.is_process_running(_pid):
				break
			OS.delay_msec(1)
		out.append_array(part)
	return out


## New pictures as Images; empty when the add-on is gone.
func take() -> Array:
	var pipe := _pipe
	if pipe == null:
		return []
	pipe.store_buffer("g".to_ascii_buffer())
	pipe.flush()
	var answer := _read(8)
	if answer.size() < 8 or answer.slice(0, 4).get_string_from_ascii() != "PICS":
		stop()
		return []
	var out := []
	for i in answer.decode_u32(4):
		var size := _read(8)
		if size.size() < 8:
			break
		var w := size.decode_u32(0)
		var h := size.decode_u32(4)
		var grey := _read(w * h)
		if grey.size() == w * h:
			out.append(Image.create_from_data(w, h, false, Image.FORMAT_L8, grey))
	return out


func stop() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	_pid = -1
	_pipe = null


## Copies the add-on and lets the system allow it to read the camera pictures. The
## password goes straight to sudo; it isn't stored, logged or part of a command line.
static func install(password: String) -> String:
	DirAccess.make_dir_recursive_absolute(ADD_ON.get_base_dir())
	if FileAccess.file_exists(ADD_ON):
		DirAccess.remove_absolute(ADD_ON)
	var f := FileAccess.open(ADD_ON, FileAccess.WRITE)
	if f == null:
		return "Can't write the add-on."
	f.store_buffer(FileAccess.get_file_as_bytes(PACKED))
	f.close()
	FileAccess.set_unix_permissions(ADD_ON, 0x1ED)   # rwxr-xr-x
	var p := OS.execute_with_pipe("sudo", ["-k", "-S", "-p", "", "setcap", "cap_sys_ptrace+ep", ProjectSettings.globalize_path(ADD_ON)])
	if p.is_empty():
		return "This system has no sudo."
	var pipe: FileAccess = p["stdio"]
	pipe.store_buffer((password + "\n").to_utf8_buffer())
	pipe.flush()
	pipe.close()   # a wrong password must not wait for a second try
	p["stdio"] = null
	var end := Time.get_ticks_msec() + 15000
	while OS.is_process_running(p["pid"]) and Time.get_ticks_msec() < end:
		OS.delay_msec(50)
	if OS.is_process_running(p["pid"]):
		OS.kill(p["pid"])
		return "The system didn't answer."
	return "" if OS.get_process_exit_code(p["pid"]) == 0 else "That didn't work. Is the password right?"
