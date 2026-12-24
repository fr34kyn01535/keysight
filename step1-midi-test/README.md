# Piano VR: step 1, MIDI test

Minimal Godot 4.6 app for the Steam Frame (native Linux ARM64, OpenXR). It shows:

- a virtual 88-key keyboard at real size that lights up on every key press (colour = velocity);
- a live MIDI log, counters (key presses, releases, polyphony, orphan note-offs) and pedal positions;
- a diagnostics panel: platform, audio driver, OpenXR and blend modes (passthrough), ALSA cards,
  `/dev/snd` and USB devices (Yamaha and full-speed are marked);
- passthrough (alpha blend) if the runtime offers it;
- a two-point calibration (controller on A0 and on C8) that puts the virtual keyboard on the real piano.

Without a headset the app starts in a normal window, handy for testing on a PC.
With `-- --demo` it plays fake MIDI.

See [TESTPLAN.md](TESTPLAN.md) for the test on the headset.

## Structure

| File | Role |
|---|---|
| `scripts/main.gd` | XR startup, passthrough, scene, controls, panels, calibration, demo |
| `scripts/midi_monitor.gd` | Opening/rescanning MIDI, events to signals, statistics |
| `scripts/piano_keyboard.gd` | 88-key geometry at real size + placing by two corner points (reusable in steps 2-3) |
| `scripts/diagnostics.gd` | System information from `/proc` and `/sys` (no external tools needed in the runtime container) |
| `export_presets.cfg` | `Steam Frame Arm64` (Linux arm64) and a PC preset |

## Known pitfalls (verified)

- **Godot's ALSA MIDI needs a real audio driver.** Godot 4.6 only loads `libasound` with the
  ALSA or PulseAudio audio driver. With the Dummy driver `OS.open_midi_inputs()` crashes (reproduced
  in headless mode). The app checks this and then disables MIDI with a message.
- **No automatic hotplug.** Godot only scans MIDI devices in `open_midi_inputs()`. The app
  rescans every 3 s while nothing has been found; after that with B/Y.
- **Note-off as "note-on with velocity 0"** is correctly treated as a release.

Tested with Godot 4.6.2 on Linux x86_64 (headless + Xvfb, with the demo). Not yet tested on the Frame
itself or with the real piano: that is exactly what the test plan is for.

## Credits

The approach to alignment (keyboard at real size, tiles per key) was studied in
[piARno](https://github.com/piARn0/piARnoApp) (MIT). The code here is newly written.
