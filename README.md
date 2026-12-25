# KeySight

**Learn piano on your own piano, in mixed reality.** KeySight is an open-source app for the
Valve **Steam Frame** that runs natively on the headset (Godot 4.6, Linux ARM64, OpenXR). It
reads your digital piano over USB-MIDI and uses passthrough to drop falling notes straight onto
your real keys.

![Menu](docs/menu.png)

> **Status: early.** This is a hobby project, tested on a Steam Frame with two keyboards so far
> (see [Tested keyboards](#tested-keyboards)). Expect rough edges. Feedback and pull requests are
> very welcome.

## Features

- **Falling notes on your real keys**, in the style of Synthesia. A bar's bottom edge reaches
  the key exactly when you should play it, and its length is the note length. Notes are drawn
  as glowing neon tiles (left hand cyan, right hand violet) with a soft light beam towards the
  key and a glow where they land; edges are anti-aliased (MSAA). The target key lights up just
  before the note arrives, then turns green when you hit it and red for a wrong key.
- **Sheet music view** (optional): a grand staff on the panel above the keys, where a paper
  score would stand. Note values with stems and flags, clefs, key signature (from the file or
  estimated), time signature and bar lines, a cursor and a page turn per system. Played notes
  turn green, missed ones red. Choose falling notes, score, or both with *View*
  (Falling / Score / Both); with both, the falling notes get shorter so they don't touch
  the score. The panel's height and tilt can be adjusted under *Adjust*. Notation from MIDI
  is an approximation: quantised to 16ths, no ties or beams, simplified rests.
- **Wait mode**: the song pauses at every chord until you've played all of its notes. The clock
  starts on your first correct key.
- **Play-along mode** at 30-150 % tempo, with timing measured per note.
- **Practise one hand**: the other hand's notes are shown dimmed and aren't required.
- **Your own MIDI files** (`.mid`, format 0 and 1). Hands are taken from the two note tracks,
  or split at middle C if there's only one track.
- **Feedback**: hit/wrong/missed per note, plus a results card with accuracy, timing, the
  hardest passage and one practice tip. A full report covers early/late tendency, swapped
  keys, left vs right hand, black vs white keys, note release, dynamics and pedalling.
  Each song keeps your best score.
- **Calibration by touching keys**: press a few real keys with the controller tip, and since
  MIDI tells the app exactly which key it was, a least-squares fit lines up all 88 keys,
  including your piano's exact width. You can fine-tune the result with the thumbsticks.
- **Refresh rate** 72 / 90 / 120 Hz (button *Hz*), holding a steady 90 fps with all effects.
- **Tested**: a self-test (MIDI parsing, calibration maths, scoring, notation, a regression test
  for MIDI dropping out) plus a [hardware checklist](docs/HARDWARE_TEST.md) for the headset.
- **Three languages**: English, German and Dutch. KeySight follows the system language (English if
  it has no translation) and you can switch in the menu.
- **Hands-free controls**: the middle (sostenuto) pedal starts and pauses. In the menu, the
  white keys around the middle C operate the menu.

| Lesson (falling notes + score) | Score view |
|---|---|
| ![Lesson: neon falling notes with the score above](docs/lesson.png) | ![Score view](docs/score.png) |

![Results card](docs/results.png)

*Screenshots are from the desktop build. On the headset you see your room and piano behind the overlay.*

## Requirements

- Valve Steam Frame with **Developer Mode** enabled (to copy files over SSH)
- A digital piano or keyboard with **USB-MIDI** (class compliant), plus a cable to the headset's
  USB-C port. Some full-speed (USB 1.1) instruments only work through a small USB hub.
- To build: [Godot 4.6.2](https://godotengine.org/download/archive/4.6.2-stable/) with its export
  templates (they include `linux_release.arm64`)

### Tested keyboards

| Keyboard | Result |
|---|---|
| Yamaha Clavinova CLP-230 | Works. Development setup. |
| StudioLogic SL88 Studio | Works: detected as `SL STUDIO`, calibration (fit 3.7 mm, width within 0.5 cm), wait mode and play-along at a steady 72 fps. Pedals not tested yet. It is a MIDI controller without its own sound, so KeySight plays the piano. |

## Build

```bash
cd step2-learn
godot --headless --path . --import
godot --headless --path . -- --selftest            # MIDI parsing, calibration maths, scoring
godot --path . -- --demo --song 3 --nowait           # desktop demo that plays by itself
godot --headless --path . --export-release "Steam Frame Arm64"
# -> step2-learn/build/frame-arm64/KeySight.arm64 (a single file with the game data inside)
```

## Install on the headset

1. On the Frame, turn on Developer Mode and set a password, then enable SSH.
2. Copy the binary and make it executable:
   ```bash
   ssh steamos@<headset-ip> "mkdir -p ~/keysight/songs"
   scp step2-learn/build/frame-arm64/KeySight.arm64 steamos@<headset-ip>:keysight/
   ssh steamos@<headset-ip> "chmod +x ~/keysight/KeySight.arm64"
   ```
   Optionally copy `step2-learn/tools/keysight.sh` next to it (`chmod +x`) and start that
   instead: it writes a log, installs staged updates and applies the *Hz* choice.
3. Add it (or `keysight.sh`) to Steam as a **non-Steam game**, for example with the SteamOS Devkit Client
   (Title Upload, start command `KeySight.arm64`), or from desktop mode. KeySight runs fine
   without a Steam Linux Runtime.
4. Plug the piano into the headset and start KeySight from your library.

**Piano over Wi-Fi:** the headset has a single USB port. So it can charge while you play, *Options → Piano over Wi-Fi*
takes the notes from the network. Plug the piano into an Android phone, open the address KeySight shows in Chrome and allow MIDI; no app
is needed. On the phone you also choose where the sound comes from: headset, phone, both or neither. The page comes from the headset with a certificate of its own, so Chrome warns once. Or use RTP-MIDI (AppleMIDI): built
into macOS, with programs for Windows, Linux and Android; it connects to the headset's address, port 5004.

**Difficulty:** every song has a rating from 1 to 10, worked out from its notes: speed, chords, jumps, and how much the hands do
different things in the hardest passages. In the song's details it is that of the chosen level. The list can be sorted by it.

**More songs:** *Search for more songs on GitHub* below the song list opens the song sources: public git repositories with
MIDI files or MusicXML. Search GitHub (only repositories with songs in them are shown), or type the address
of any repository on GitHub, GitLab, Codeberg or another Forgejo / Gitea. KeySight fetches the list of files and then
only the songs you choose, or all of them if you ask for it. The licence shown is the one the repository states; only load what you
are allowed to use. GitHub answers 60 questions an hour without a login. A login needs an OAuth app
(with device flow, no rights): put its client ID into `GITHUB_CLIENT_ID` in `scripts/git_host.gd`.

**Your own songs:** put `.mid`, `.mxl` or `.musicxml` files in a `songs/` folder next to `KeySight.arm64`, or in
`~/.local/share/KeySight/songs/`. A subfolder (`songs/Jazz/`) becomes a genre in the menu. Settings, calibration, scores and reports are stored in
`~/.local/share/KeySight/`.

**Keyboards without sound** (MIDI controllers): KeySight plays the piano itself, with samples of the
*Salamander Grand Piano* by Alexander Holm. *Sound* in the menu switches it on or off; it starts switched
on for controllers KeySight knows (the SL88 Studio so far). A folder `piano/` next to `KeySight.arm64`
with files named `<MIDI note>_<velocity>.oga` replaces the built-in samples.

## Controls

| Where | Action |
|---|---|
| Controller | Point at the panel and pull the trigger. The stick scrolls the song list. A/X start or pause, B/Y restart. |
| Menu, middle | Search field, then the songs by *Genre*, *Composer* or *Source*. Choosing a song plays its first 15 seconds (switch off with *Song preview*) |
| Menu, right | The chosen song and how to play it: *Arcade* or *Classic*, *Level*, *Length*, *Hands* (both / left / right), *Mode* (wait / play along), *Start* |
| *Arcade* / *Classic* | Presets for the options below. Arcade: falling notes only, all effects, points, bonus and modifiers. Classic: sheet music, no sparks, no points, no modifiers. With the bonus on, *Play along* shows above it whether a note was too early, perfect (within 50 ms) or too late. The keys to press next have a frame that breathes; from a bonus of x2 on fine sparks trickle down on them. Both show how many notes in a row you played without a mistake. |
| *Level* | *Easy*: only the melody, one note at a time. *Medium*: melody and the lowest notes of the left hand, at most one per beat. *Full*: as written. |
| *Length* | *Short*: about the first half, in long pieces the first minute or less. *Normal*. *Long*: twice in a row, long pieces once. *Für Elise* is the whole piece in *Long*; *Normal* is its first part, *Short* the opening. In your own MIDI files the markers `Short` and `Normal` do the same. Every level and length keeps its own best score. |
| Menu, *Modifiers* | A picture for each; point at it to read what it does. *Practice speed* (30-150 % of the song's own tempo), *App plays the other hand* (when you practise one hand), *Don't light up the keys*, *Restart on a mistake*, *Repeat the song* |
| Menu, *Look* | *View* (falling notes / score / both), colours per hand or per note name, note style (neon, solid, outline, glass), *Glow*, *Beams*, *Sparks* for every note you hit, *Random*, *Finger numbers* on the falling notes or on the keys (1 is the thumb; the app works out a comfortable fingering, your teacher or edition may choose another). The chosen song falls for a moment to show the result. |
| Menu, *Options* | *Sound* (built-in piano) and its volume, *Passthrough*, *Keys* (how visible the virtual keys are: thin, faint, solid, only the ones that light up, or off), *Follow the piano* (see below), *Calibrate*, *Adjust*, *Hz* (72 / 90 / 120), language, *Diagnostics*. Under *Game*: *Allow modifiers*, *Notes in a row*, *Points*, *Bonus meter* (x2, x4 and x8 after 4, 12 and 28 notes without a mistake; a mistake halves it) |
| Piano only | White keys get a coloured plate and a caption with the current setting. The middle C always is the main thing: *Start*, *Continue*, *Again*. Left of it is what you play (song, hand, speed, level, length, group, and whether the groups are genres, composers, sources or difficulty), right of it how (mode, arcade / classic, one key for each modifier, green = on). *Settings*, far right, shows sound, volume, language, search, song sources and the like on the keys. After a song and while paused there are menu, restart and next song next to the middle C. The two lowest white keys together pause a song (not in songs that use them). Smaller keyboards leave out the outer ones. The middle pedal starts, pauses or restarts. |
| Desktop (testing) | Mouse on the panel, or click a key to play it. Menu: arrow keys and Enter, Page up / down for the song. Lesson: Space, arrow keys (song/tempo), W, H, R, B (-5 s), K, P, Esc |

**Calibration:** press *Calibrate*, hold a controller and use the yellow dot to press real keys one
at a time, near their front edge: first far left, then far right, then a few in the middle.
Then press *Done*. Use *Adjust* to nudge the keyboard with the sticks (right stick: sideways
and depth, left stick: height and rotation), and to move the panel higher or lower or tilt it.

**After the start** KeySight asks which piano it is (once per piano: number of keys, and whether it makes a
sound itself; pianos it knows only need a confirmation) and then where it is. With *Follow the piano*
looking at the keys is enough, otherwise you calibrate with a controller.

**Follow the piano** (Steam Frame, optional): after a while the headset's idea of the room can shift by
a few centimetres, and when you take it off and on again it may even begin a new room. With this option KeySight looks at the real keys every few seconds through the
headset's tracking cameras and puts the virtual ones there; the calibration is only the first guess, and
what you set with *Adjust* stays on top. When both cameras see the piano somewhere else, a warning
with a progress bar appears in the middle of the view until the keys are right again. It works without AI: the pattern of black
and white keys is known. SteamOS doesn't give games these pictures, so a small add-on
(`step2-learn/camera/keysight_cam.c`) borrows them read-only from SteamVR's tracking service. The first
time KeySight asks for your password once, to let the system allow that. The add-on only runs while
KeySight does and sends nothing anywhere. This is not an official interface: an update of SteamOS can
break it, and then the option simply shows *no pictures*. To remove it, delete
`~/.local/share/KeySight/camera`. Building KeySight yourself: run
`step2-learn/camera/build.sh steamos@frame.local` first, it compiles the add-on on the headset.

## Known limits

- **No hand tracking** on the Frame (yet), so you put the controllers down while you play.
- **Refresh rate**: by default SteamVR offers a non-Steam app only 72 Hz. The *Hz* button saves
  72, 90 or 120 Hz; the launcher script then sets that as SteamVR's per-app preference
  (`steam.app.<appid>.preferredRefreshRate` via `vrcmd`), so it applies from the next start.
  The neon effects and score run at a steady 90 fps (11.1 ms) on the Frame.
- Apps can't access the cameras, so calibration works by touching keys rather than by
  recognising the keyboard visually.
- **No backing track**: KeySight sounds the keys you play (see *Keyboards without sound*) and, with the
  modifier *App plays the other hand*, the hand you are not practising.
  Godot has no MIDI output.

## Troubleshooting

- **No MIDI device / audio driver "Dummy"**: Godot only loads ALSA MIDI with a real audio driver.
  Add `--audio-driver ALSA` to the launch options.
- **Piano not detected**: check `cat /proc/asound/cards` over SSH. Full-speed USB instruments
  sometimes fail on the direct port; try a USB 2.0 hub (with power delivery so the headset
  keeps charging).
- **Keyboard overlay in the wrong place**: run *Calibrate* again. The overlay is stored relative
  to the SteamVR play area, so recentring can move it.
- Logs: start the binary from a shell, or wrap it in a script that writes stdout to a file.

## Repository

| Folder | Contents |
|---|---|
| `step2-learn/` | **KeySight** (Godot project). Scripts are in `scripts/`; `tools/make_songs.py` generates songs 00 to 19, `tools/import_mutopia.py` fetches the others. |
| `step1-midi-test/` | The first prototype: checks that USB-MIDI and passthrough work on the Frame, with a diagnostics panel. |
| `artwork/` | Steam library artwork plus the script that makes it |
| `docs/` | Screenshots and the hardware checklist |

## Roadmap

- Hand tracking once the Frame offers it
- Loop a passage, metronome, count-in
- Sheet-music view, finger numbers
- Simpler installation (a ready-made release)

## Contributing

Issues and pull requests are welcome, especially reports from other pianos and keyboards: tell
us whether it was detected, and the output of `cat /proc/asound/cards`. Please run the self-test, and the hardware checklist in [docs/HARDWARE_TEST.md](docs/HARDWARE_TEST.md) if you have a headset,
before sending a PR. Songs you contribute must be public-domain compositions in your own
arrangement, or come with a licence that allows redistribution.

**Adding a language** takes one file: copy `step2-learn/translations/messages.pot` to `<code>.po` (for
example `fr.po`), set `Language:` in its header and translate the `msgstr` lines. The `msgid` lines are
the English source texts; leave them as they are, and keep placeholders such as `%d` in the same order.
KeySight finds the file by itself and adds it to the language button. The self-test reports missing
texts and placeholders that don't match. The bundled font covers Latin script only.

**New or changed texts** in the scripts are written in English and also go into `messages.pot` and the
`.po` files; the self-test tells you which ones are missing.

## Credits and licences

- Code: MIT, see [LICENSE](LICENSE). Built with the help of Claude (Anthropic).
- The falling-tile idea and per-hand colours were inspired by
  [piARno](https://github.com/piARn0/piARnoApp) (MIT). See [THIRD_PARTY.md](THIRD_PARTY.md).
- Font: Atkinson Hyperlegible (SIL Open Font License 1.1).
- Piano sound: [Salamander Grand Piano V3](https://github.com/sfzinstruments/SalamanderGrandPiano) by
  Alexander Holm, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), shortened and converted.
- Bundled songs: a C major scale, *Twinkle Twinkle Little Star* and *Frère Jacques*
  (traditional), Beethoven's *Ode to Joy* and the whole *Für Elise*, plus a song pack with
  five well-known tunes (from *Happy Birthday* to Petzold's *Minuet in G*) and ten Christmas
  carols (from *Silent Night* to *O Holy Night*). All are public-domain
  compositions in new arrangements made for this project (MIT), generated by
  `step2-learn/tools/make_songs.py`. Only *Für Elise* is the original; its notes follow the
  public-domain edition of the [Mutopia Project](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=931).
- 79 original piano pieces from the same project, all public domain: from Burgmüller's easy studies and
  Bach's *Prelude in C* to *Clair de Lune*, *Gymnopédie no. 1* and *The Entertainer*. Sources and typesetters:
  [MUTOPIA.txt](step2-learn/songs/MUTOPIA.txt).
- Artwork: AI-generated (ChatGPT) for this project.
