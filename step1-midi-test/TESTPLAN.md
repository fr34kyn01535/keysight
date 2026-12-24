# Test plan step 1: Clavinova CLP-230 → Steam Frame (USB-MIDI)

Goal: before we build lessons, be sure that (a) the headset sees the piano, (b) a
native Godot app receives the notes and (c) passthrough is available to apps.
Allow about 45 minutes. Fill in the table at the bottom and send me the file
`piano_vr_diagnostics.txt`.

## What you need

- Clavinova CLP-230 with a **USB-B to USB-C** cable (or USB-B to USB-A plus a hub).
- **Strongly recommended:** a small USB-C hub with USB 2.0 ports and **PD pass-through** (charging).
  The CLP-230 is a "full-speed" USB 1.1 device. Exactly that kind of device currently sometimes fails
  on the Frame's direct port and does work through a hub
  ([SteamOS issue #2846](https://github.com/valvesoftware/steamos/issues/2846)). With a PD hub
  the Frame also charges while you play.
- PC with the **SteamOS Devkit Client** and **Godot 4.6** (with export templates).
- Steam Frame with **Developer Mode** on (Settings › System › Developer Mode) and a password set.

---

## Phase 0: does SteamOS see the piano? (10 min, no app yet)

1. Switch the piano on and connect it **directly** to the Frame.
2. Log in from your PC: `ssh steamos@<headset-ip>`
3. Run this and keep the output:
   ```bash
   cat /proc/asound/cards
   ls -l /dev/snd/
   lsusb 2>/dev/null || ls /sys/bus/usb/devices/
   sudo dmesg | tail -40
   ```
   **Good:** `cards` has a Yamaha line (e.g. `CLP-230` or `Digital Piano`) and `/dev/snd/` has a `midiC?D0`.
   **Bad:** `dmesg` shows `error -71` or `device descriptor read`. Then try the hub (step 5).
4. Raw MIDI test (replace `C1` with the number from step 3):
   ```bash
   cat /dev/snd/midiC1D0 | od -An -tx1 -w3
   ```
   Play a few keys. You should see lines such as `90 3c 45` (note on) and `90 3c 00` (note released).
   An `fe` that keeps coming back is the Clavinova's "active sensing", which is normal. Stop with Ctrl+C.
5. If it doesn't work directly, repeat 3 and 4 **through the hub**. If it still doesn't work, test the
   piano's 5-pin **MIDI OUT** with a class-compliant USB-MIDI cable (also through the hub).

If phase 0 succeeds, the project's biggest uncertainty is gone.

## Phase 1 (optional): the app on your PC

1. Open the folder `step1-midi-test` in Godot 4.6 (Import › `project.godot`).
2. Press F5. Without a headset the app starts in a normal window.
3. Without a piano: start with `-- --demo` (Project › Project Settings › Run › Main Run Args `--demo`,
   or from the command line `godot --path . -- --demo`). You will see fake notes light up.
4. With the piano connected to your PC: every key press should light up. (On Windows the CLP-230
   may need the Yamaha USB-MIDI driver. On Linux and the Frame it doesn't.)

## Phase 2: the app on the Steam Frame

1. In Godot: Project › Export › preset **Steam Frame Arm64** › Export Project
   (not "Export PCK"). Or from the command line:
   `godot --headless --path . --export-release "Steam Frame Arm64"`
   The result is in `build/frame-arm64/`.
2. SteamOS Devkit Client › Title Upload:
   - Name: `Piano VR MIDI Test`
   - Local Folder: `build/frame-arm64`
   - Start Command: `PianoVRMidiTest.arm64`
   - Runtime: **Steam Linux Runtime 3.0 ARM64 (Sniper)**
3. Upload, then Start. The app is also in your library under Non-Steam › Devkit Game.
4. If the diagnostics panel shows `Audio driver: Dummy`: set
   `%command% --audio-driver ALSA` under Properties › Launch Options and start again. (Godot only loads
   the ALSA MIDI library with a real audio driver.)

### Controls in the headset

| Button | Action |
|---|---|
| Right trigger | Calibrate: 1st time front left corner of A0, 2nd time front right corner of C8 (yellow dot = measuring point) |
| A / X | Passthrough on/off |
| B / Y | Rescan MIDI (after unplugging/plugging in) |
| Left trigger | Reset statistics + save diagnostics |

## Checklist on the headset

| # | Test | How | Expected | Result |
|---|---|---|---|---|
| 1 | Audio driver | Diagnostics panel on the right | `PulseAudio` or `ALSA`, not `Dummy` | |
| 2 | OpenXR | Diagnostics panel | `OpenXR initialised: true`, with the system name | |
| 3 | Passthrough | Diagnostics panel + look | `ALPHA_BLEND ... true` and you see your room behind the keyboard | |
| 4 | USB | Diagnostics panel | Line with `0499` and `<== YAMAHA`, speed 12 | |
| 5 | MIDI input | Top panel | The name of the Clavinova instead of "NO MIDI device" | |
| 6 | All 88 keys | Glissando from A0 to C8, white and black | Every key lights up, including A0 and C8 | |
| 7 | Velocity | Very soft, then very hard | Velocity runs from about 5-20 to 110-127; colour from blue to orange | |
| 8 | Polyphony | Both forearms on the keys, then release | "Max at once" 15 or more; then "Held now 0" and Key presses = Released | |
| 9 | Pedals | Press each pedal slowly | sustain (CC64), sostenuto (CC66) and soft (CC67) move; note whether sustain gives values in between | |
| 10 | Latency | Fast repeated notes | Light and sound feel simultaneous | |
| 11 | Hotplug | Unplug the cable and plug it back in, then B/Y | Device appears again | |
| 12 | Calibration | Right trigger on A0 front left, then C8 front right | Measured ≈ 122 cm; virtual keyboard sits on the real one (note the difference in cm) | |
| 13 | Stability | Play for 10 minutes | No stuck notes, no stutter | |
| 14 | Charging (hub) | With a PD hub and charger | Battery rises or stays level | |

## Sending back the results

The app writes `piano_vr_diagnostics.txt` at startup and every time you pull the left
trigger. The full path is at the top of the diagnostics panel (`user://`).
Copy it to your PC, for example:

```bash
scp "steamos@<headset-ip>:~/.local/share/godot/app_userdata/Piano VR MIDI Test/piano_vr_diagnostics.txt" .
```

Send me that file, the output of phase 0 and the completed table. They decide what step 2 will be.
