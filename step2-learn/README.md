# KeySight

Learn to play the piano on your own piano with the Steam Frame. KeySight runs natively on the Frame
(Godot 4.6, Linux ARM64, OpenXR) and lays falling notes over the real keys (passthrough).

## What it does

- **Falling notes** in a vertical plane on the back edge of the keys. The bottom of a bar touches
  the key exactly when you have to press it, and the length of the bar is the duration.
  Right hand violet, left hand cyan (neon bars with a glow). The target key lights up beforehand:
  green = hit, red = wrong. There is a soft glow where the bar touches the key.
- **Wait mode**: the clock stands still at every chord (notes within 40 ms) until you have pressed
  all of its notes. You may be 0.35 s early. The clock starts on the first correct key.
- **Play along** at 30-150% tempo. Practise **per hand**: the other hand is shown dimmed
  and isn't required.
- **MIDI files**: format 0 and 1, tempo changes, running status, pedal (CC64). The drum channel
  is skipped. Hands: with two tracks, the track with the highest average pitch is the
  right hand; otherwise the notes are split at middle C.
  Your own files: put `.mid` files in `~/keysight/songs` on the headset (next to
  `KeySight.arm64`), or in `user://songs`. A subfolder becomes a category in the menu.
- **Feedback**: hit/wrong/missed per note while you play. Afterwards a results card
  (percentage, hit/wrong/missed/streak, timing, hardest passage, one tip) and a full report
  in `reports/` with timing (early/late, spread), swapped keys, left against right hand,
  white against black, release of long notes, dynamics, pedal changes and tips.
  The best score per song is shown in the song list.
- **Automatic calibration**: press a few real keys with the yellow dot of a controller.
  MIDI tells the app exactly which key it was. A least-squares line gives the place,
  direction and width of your keyboard. Outliers, two keys at once and a width that is
  more than 5% off are refused. With **Adjust** you can then still shift the keyboard with the
  sticks, move it up or down and rotate it. The result is saved.

## Controls

| Where | Action |
|---|---|
| Controller | Point at the panel, trigger = click, stick = scroll the list. A/X start/pause, B/Y restart |
| Without a controller | Middle pedal = start/pause/restart. In the menu: lowest A = previous song, lowest B = next song |
| PC (testing) | Mouse on the panel, space, arrow keys (song/tempo), W, H, R, B (-5 s), K, P, Esc |

## Building and testing

```bash
godot --headless --path . --import
godot --headless --path . -- --selftest          # MIDI, calibration maths, wait mode, scores
godot --path . -- --demo --song 5 --nowait        # plays by itself, with small mistakes
godot --headless --path . --export-release "Steam Frame Arm64"   # -> build/frame-arm64/KeySight.arm64
```

On the headset it lives in `~/keysight` (`keysight.sh` starts the app and writes
`keysight_last_run.log`) and in the library as the non-Steam shortcut **KeySight**.
User data (calibration, settings, scores, reports): `~/.local/share/KeySight/`.

## Structure

| File | Role |
|---|---|
| `scripts/main.gd` | XR, scene, states (menu/lesson/results/calibration), input, saving |
| `scripts/app_ui.gd` | Interface: theme, menu, lesson bar, results card, calibration, diagnostics |
| `scripts/languages.gd` | Finds the translations in `translations/` and switches language |
| `scripts/vr_screen.gd` | SubViewport on a plane; ray/mouse to button events |
| `scripts/practice_session.gd` | Song clock, wait mode, hit/wrong/missed, report and tips |
| `scripts/note_highway.gd` | Falling notes (MultiMesh), glow, key hints |
| `scripts/score_model.gd`, `scripts/score_view.gd` | Notation from MIDI and drawing the score |
| `scripts/midi_file.gd` | Reads MIDI files (SMF) |
| `scripts/auto_calibrator.gd` | Calibration with MIDI + controller position |
| `scripts/piano_keyboard.gd` | 88-key keyboard at real size, layers for hint/press/flash |
| `scripts/midi_monitor.gd`, `scripts/diagnostics.gd` | From step 1 |
| `scripts/piano_sound.gd` | Piano sound for keyboards without their own |
| `scripts/legacy_files.gd` | Takes over user data saved under the old Dutch names |
| `scripts/selftest.gd` | Self-test without a headset |

## Licences and credits

- Idea and colours of the falling tiles per hand: [piARno](https://github.com/piARn0/piARnoApp)
  (MIT, © 2016 Joong-Won Seo, Mohammad Naanaa, Jack Sterling Klusmann). The code here is newly
  written in GDScript. piARno is a Quest app in C++ and can't run on the Frame directly.
- The songs in `songs/` are free compositions (public domain) in our own arrangements, made
  with `tools/make_songs.py`. Your own songs are not built into the app.
- Font: Atkinson Hyperlegible, © 2020 Braille Institute of America, SIL Open Font License
  1.1 (`fonts/OFL.txt`).
- The piano makes the sound itself; for silent keyboards `scripts/piano_sound.gd` plays samples
  from `piano/` (Salamander Grand Piano V3, Alexander Holm, CC BY 3.0).
  Godot has no MIDI output, so there is no accompaniment.
