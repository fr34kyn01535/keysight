class_name MidiMonitor
extends Node
## Opens all MIDI inputs, turns Godot MIDI events into simple
## signals and keeps statistics for the test.
##
## Hotplug: Godot only scans MIDI devices in open_midi_inputs(). So while
## there is no device we rescan every few seconds, which lets you
## connect the piano after the app has started.

signal note_on(note: int, velocity: int, channel: int)
signal note_off(note: int, channel: int)
signal control_change(controller: int, value: int, channel: int)
signal devices_changed(devices: PackedStringArray)
signal raw_event(text: String)

const RESCAN_INTERVAL := 3.0

var devices := PackedStringArray()
var held := {}                 # note -> velocity
var _held_since := {}          # note -> [msec, channel]
var _told_double := false
var total_note_ons := 0
var total_note_offs := 0
var total_events := 0
var max_polyphony := 0
var orphan_note_offs := 0      # note-off without a preceding note-on
var sustain := 0               # CC64 (0..127, the Clavinova sends half-pedal)
var sostenuto := 0             # CC66
var soft := 0                  # CC67
var velocity_min := 128
var velocity_max := -1
var last_event_msec := 0
var other_messages := {}       # name -> count (clock, active sensing, ...)

var _rescan_timer := 0.0
var _opened := false
var _network := ""              # name of a piano that plays over the network


func _ready() -> void:
	rescan()


## Godot only loads libasound (needed for ALSA MIDI) with the ALSA or
## PulseAudio audio driver. With the Dummy driver (e.g. --headless)
## open_midi_inputs() crashes, so we skip MIDI then.
static func midi_backend_ok() -> bool:
	if OS.get_name() != "Linux":
		return true
	var drv := AudioServer.get_driver_name()
	return drv == "ALSA" or drv == "PulseAudio"


func rescan() -> void:
	if not midi_backend_ok():
		raw_event.emit("[error] audio driver '%s': MIDI disabled. Start with --audio-driver ALSA" % AudioServer.get_driver_name())
		set_process(false)
		return
	# Only close if we opened before: close without open can
	# crash in Godot 4.6 (seen in headless mode).
	if _opened:
		OS.close_midi_inputs()
	OS.open_midi_inputs()
	_opened = true
	var now := _all_inputs()
	if now != devices:
		devices = now
		devices_changed.emit(devices)
	raw_event.emit("[scan] %d MIDI input(s): %s" % [devices.size(), ", ".join(devices)])


func _all_inputs() -> PackedStringArray:
	var list := OS.get_connected_midi_inputs() if _opened else PackedStringArray()
	if _network != "":
		list.append(_network)
	return list


## A piano that is connected over the network; "" = no longer.
func set_network_device(name: String) -> void:
	_network = name
	var now := _all_inputs()
	if now != devices:
		devices = now
		devices_changed.emit(devices)


## A MIDI message that came over the network.
func network_message(status: int, data1: int, data2: int) -> void:
	var e := InputEventMIDI.new()
	e.message = (status >> 4) as MIDIMessage
	e.channel = status & 0x0F
	match e.message:
		MIDI_MESSAGE_NOTE_ON, MIDI_MESSAGE_NOTE_OFF:
			e.pitch = data1
			e.velocity = data2
		MIDI_MESSAGE_CONTROL_CHANGE:
			e.controller_number = data1
			e.controller_value = data2
	_input(e)


func _process(delta: float) -> void:
	# Note: don't close automatically when the device "seems gone". Godot reads
	# /proc/asound/cards as an empty file, which made this close MIDI every 3 s
	# (notes and releases were lost). The launcher script filters the log
	# spam after unplugging.
	if devices.is_empty():
		_rescan_timer += delta
		if _rescan_timer >= RESCAN_INTERVAL:
			_rescan_timer = 0.0
			rescan()


func reset_stats() -> void:
	total_note_ons = 0
	total_note_offs = 0
	total_events = 0
	max_polyphony = held.size()
	orphan_note_offs = 0
	velocity_min = 128
	velocity_max = -1
	other_messages.clear()


func _input(event: InputEvent) -> void:
	if not event is InputEventMIDI:
		return
	var e := event as InputEventMIDI
	total_events += 1
	last_event_msec = Time.get_ticks_msec()
	match e.message:
		MIDI_MESSAGE_NOTE_ON:
			# Many keyboards send "note on with velocity 0" as note-off.
			if e.velocity == 0:
				_handle_off(e.pitch, e.channel)
			else:
				_handle_on(e.pitch, e.velocity, e.channel)
		MIDI_MESSAGE_NOTE_OFF:
			_handle_off(e.pitch, e.channel)
		MIDI_MESSAGE_CONTROL_CHANGE:
			match e.controller_number:
				64:
					sustain = e.controller_value
				66:
					sostenuto = e.controller_value
				67:
					soft = e.controller_value
			control_change.emit(e.controller_number, e.controller_value, e.channel)
			raw_event.emit("CC%-3d = %3d   ch %d" % [e.controller_number, e.controller_value, e.channel + 1])
		_:
			var n := _message_name(e.message)
			other_messages[n] = int(other_messages.get(n, 0)) + 1
			# Don't spam the log with clock/active sensing.
			if e.message != MIDI_MESSAGE_TIMING_CLOCK and e.message != MIDI_MESSAGE_ACTIVE_SENSING:
				raw_event.emit("%s  ch %d" % [n, e.channel + 1])


func _handle_on(note: int, velocity: int, channel: int) -> void:
	# Some pianos send every key twice (layers or zones on several channels). A key
	# that hasn't been released can't be pressed again; after a second we assume that
	# the release was lost.
	var now := Time.get_ticks_msec()
	if held.has(note) and now - int(_held_since[note][0]) < 1000:
		if not _told_double:
			_told_double = true
			raw_event.emit("[midi] this piano sends keys twice (channels %d and %d), the second one is ignored" % [_held_since[note][1] + 1, channel + 1])
		return
	_held_since[note] = [now, channel]
	total_note_ons += 1
	held[note] = velocity
	max_polyphony = maxi(max_polyphony, held.size())
	velocity_min = mini(velocity_min, velocity)
	velocity_max = maxi(velocity_max, velocity)
	note_on.emit(note, velocity, channel)
	raw_event.emit("ON   %-4s (%3d)  vel %3d  ch %d" % [note_name(note), note, velocity, channel + 1])


func _handle_off(note: int, channel: int) -> void:
	total_note_offs += 1
	if not held.has(note):
		orphan_note_offs += 1
	held.erase(note)
	note_off.emit(note, channel)
	raw_event.emit("OFF  %-4s (%3d)            ch %d" % [note_name(note), note, channel + 1])


static func note_name(note: int) -> String:
	const NAMES := ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
	var n: String = NAMES[note % 12]
	if n == "B":
		n = TranslationServer.translate("B")   # called H in German and others (where B is B flat)
	return "%s%d" % [n, floori(note / 12.0) - 1]


static func _message_name(m: int) -> String:
	match m:
		MIDI_MESSAGE_AFTERTOUCH:
			return "Aftertouch"
		MIDI_MESSAGE_PROGRAM_CHANGE:
			return "ProgramChange"
		MIDI_MESSAGE_CHANNEL_PRESSURE:
			return "ChannelPressure"
		MIDI_MESSAGE_PITCH_BEND:
			return "PitchBend"
		MIDI_MESSAGE_SYSTEM_EXCLUSIVE:
			return "SysEx"
		MIDI_MESSAGE_TIMING_CLOCK:
			return "Clock"
		MIDI_MESSAGE_ACTIVE_SENSING:
			return "ActiveSensing"
		MIDI_MESSAGE_START:
			return "Start"
		MIDI_MESSAGE_STOP:
			return "Stop"
	return "Msg%d" % m
