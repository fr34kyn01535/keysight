"""Generates the bundled practice songs as Standard MIDI Files (format 1).

All pieces are public-domain compositions; the arrangements below are written
for KeySight and released under the project's MIT licence.
Track 1 = tempo, track 2 = right hand, track 3 = left hand.

Usage: python make_songs.py   (writes into ../songs)
"""
import os
import struct

TPQ = 480
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "songs")
NAMES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def pitch(n):
    """'C4' -> 60, 'D#5' -> 75, 'Bb3' -> 58."""
    base = NAMES[n[0]]
    i = 1
    if n[i] == "#":
        base += 1
        i += 1
    elif n[i] == "b":
        base -= 1
        i += 1
    return 12 * (int(n[i:]) + 1) + base


def voice(spec, beat=1.0):
    """'C4:1 D4:0.5 r:0.5 C4+E4+G4:2' -> [(start, dur, [pitches])] in quarter notes."""
    t = 0.0
    out = []
    for tok in spec.split():
        name, d = tok.split(":")
        d = float(d) * beat
        if name != "r":
            out.append((t, d, [pitch(p) for p in name.split("+")]))
        t += d
    return out


def vlq(v):
    b = [v & 0x7F]
    v >>= 7
    while v:
        b.insert(0, (v & 0x7F) | 0x80)
        v >>= 7
    return bytes(b)


def track(events, name):
    """events: [(tick, bytes)]"""
    data = b"\x00\xff\x03" + vlq(len(name)) + name.encode()
    last = 0
    for tick, msg in sorted(events, key=lambda e: (e[0], e[1][0] & 0xF0 != 0x80)):
        data += vlq(tick - last) + msg
        last = tick
    data += b"\x00\xff\x2f\x00"
    return b"MTrk" + struct.pack(">I", len(data)) + data


def notes_track(notes, name, vel, ch):
    ev = []
    for start, dur, ps in notes:
        on = int(round(start * TPQ))
        off = int(round((start + dur * 0.95) * TPQ))
        for p in ps:
            ev.append((on, bytes([0x90 | ch, p, vel])))
            ev.append((off, bytes([0x80 | ch, p, 0])))
    return track(ev, name)


def category(fname):
    """The folder is the category in the app's menu."""
    n = int(fname[:2])
    if n == 0:
        return "Exercises"
    if n >= 10:
        return "Christmas"
    return "Classical" if n in (3, 4, 8, 9) else "Traditional"


def write(fname, title, bpm, right, left, num=4, den=4):
    us = int(60_000_000 / bpm)
    tempo = b"\x00\xff\x03" + vlq(len(title)) + title.encode()
    tempo += b"\x00\xff\x51\x03" + us.to_bytes(3, "big")
    tempo += b"\x00\xff\x58\x04" + bytes([num, {2: 1, 4: 2, 8: 3}[den], 24, 8])
    tempo += b"\x00\xff\x2f\x00"
    head = b"MThd" + struct.pack(">IHHH", 6, 1, 3, TPQ)
    body = (b"MTrk" + struct.pack(">I", len(tempo)) + tempo
            + notes_track(right, "Right hand", 84, 0) + notes_track(left, "Left hand", 64, 1))
    os.makedirs(os.path.join(OUT, category(fname)), exist_ok=True)
    with open(os.path.join(OUT, category(fname), fname), "wb") as f:
        f.write(head + body)
    print(fname, len(right), "+", len(left), "notes")


def c_scale():
    """C major scale, up and down: first right hand, then left hand, then together."""
    up = ["C", "D", "E", "F", "G", "A", "B"]
    def run(octave):
        names = [f"{n}{octave}" for n in up] + [f"C{octave + 1}"] + [f"{n}{octave}" for n in reversed(up)]
        return " ".join(f"{n}:1" for n in names) + " r:1"
    rest = "r:16"
    rh = voice(" ".join([run(4), rest, run(4)]))
    lh = voice(" ".join([rest, run(3), run(3)]))
    write("00 C major scale (exercise).mid", "C major scale", 80, rh, lh)


def twinkle():
    a = "C4:1 C4:1 G4:1 G4:1 A4:1 A4:1 G4:2 F4:1 F4:1 E4:1 E4:1 D4:1 D4:1 C4:2"
    b = "G4:1 G4:1 F4:1 F4:1 E4:1 E4:1 D4:2"
    rh = voice(" ".join([a, b, b, a]))
    la = "C3:4 F3:2 C3:2 F3:2 C3:2 G2:2 C3:2"
    lb = "C3:2 G2:2 C3:2 G2:2"
    lh = voice(" ".join([la, lb, lb, la]))
    write("01 Twinkle Twinkle Little Star (traditional).mid", "Twinkle Twinkle Little Star", 100, rh, lh)


def frere_jacques():
    """Round in two voices: the left hand enters two bars later, an octave lower."""
    tune = ("C4:1 D4:1 E4:1 C4:1 C4:1 D4:1 E4:1 C4:1 E4:1 F4:1 G4:2 E4:1 F4:1 G4:2 "
            "G4:0.5 A4:0.5 G4:0.5 F4:0.5 E4:1 C4:1 G4:0.5 A4:0.5 G4:0.5 F4:0.5 E4:1 C4:1 "
            "C4:1 G3:1 C4:2 C4:1 G3:1 C4:2")
    rh = voice(tune + " " + tune)
    low = [(s + 8.0, d, [p - 12 for p in ps]) for s, d, ps in voice(tune + " " + tune)]
    lh = [n for n in low if n[0] < 64.0]
    write("02 Frere Jacques - round (traditional).mid", "Frere Jacques (round)", 110, rh, lh)


def ode_to_joy():
    """Beethoven, Symphony no. 9, 4th movement theme."""
    a = "E4:1 E4:1 F4:1 G4:1 G4:1 F4:1 E4:1 D4:1 C4:1 C4:1 D4:1 E4:1"
    end1 = "E4:1.5 D4:0.5 D4:2"
    end2 = "D4:1.5 C4:0.5 C4:2"
    b = ("D4:1 D4:1 E4:1 C4:1 D4:1 E4:0.5 F4:0.5 E4:1 C4:1 "
         "D4:1 E4:0.5 F4:0.5 E4:1 D4:1 C4:1 D4:1 G3:2")
    rh = voice(" ".join([a, end1, a, end2, b, a, end2]))
    l1 = "C3:4 G2:4 C3:4 G2:4"
    l2 = "C3:4 G2:4 C3:4 G2:2 C3:2"
    lb = "G2:2 C3:2 G2:2 C3:2 G2:2 C3:2 C3:2 G2:2"
    lh = voice(" ".join([l1, l2, lb, l2]))
    write("03 Ode to Joy (Beethoven).mid", "Ode to Joy", 104, rh, lh)


def fur_elise():
    """Beethoven, Bagatelle WoO 59, opening section (3/8). Unit = sixteenth note."""
    s = 0.25   # a sixteenth note in quarter notes
    rh_spec = ("E5:1 D#5:1 "
               "E5:1 D#5:1 E5:1 B4:1 D5:1 C5:1 "
               "A4:2 r:1 C4:1 E4:1 A4:1 "
               "B4:2 r:1 E4:1 G#4:1 B4:1 "
               "C5:2 r:1 E4:1 E5:1 D#5:1 "
               "E5:1 D#5:1 E5:1 B4:1 D5:1 C5:1 "
               "A4:2 r:1 C4:1 E4:1 A4:1 "
               "B4:2 r:1 E4:1 C5:1 B4:1 "
               "A4:6")
    # Pickup: the first two sixteenths fall at the end of bar 1.
    pickup_shift = 4 * s
    rh = [(t + pickup_shift, d, p) for t, d, p in voice(rh_spec, s)]
    bar = 6.0 * s
    start = 2 * s + bar + pickup_shift   # pickup + first bar of sixteenths
    lh = []
    for i, chord in enumerate([("A2", "E3", "A3"), ("E2", "E3", "G#3"), ("A2", "E3", "A3"),
                               None, ("A2", "E3", "A3"), ("E2", "E3", "G#3"), ("A2", "E3", "A3")]):
        if chord is None:
            continue
        t0 = start + i * bar
        for k, n in enumerate(chord):
            lh.append((t0 + k * s, s, [pitch(n)]))
    write("04 Fur Elise - opening (Beethoven).mid", "Fur Elise (opening)", 66, rh, lh, 3, 8)


# ---- Song pack: well-known tunes and Christmas carols

QUALITIES = {"": (0, 4, 7), "m": (0, 3, 7), "7": (0, 4, 10)}


def accompaniment(chords, start):
    """'G:4 Am:2 D7:2' -> left hand: the root first, then the two upper notes."""
    out = []
    t = start
    for tok in chords.replace("|", " ").split():
        name, d = tok.split(":")
        d = float(d)
        root = name[:2] if name[1:2] in ("#", "b") else name[:1]
        low = pitch(root + "2")
        if low < 41:   # F2..E3 is a comfortable range and stays below the melody
            low += 12
        chord = [low + i for i in QUALITIES[name[len(root):]]]
        if d >= 3 and d % 3 == 0:
            out += [(t, d / 3, chord[:1]), (t + d / 3, d / 3, chord[1:]), (t + 2 * d / 3, d / 3, chord[1:])]
        elif d >= 2:
            out += [(t, d / 2, chord[:1]), (t + d / 2, d / 2, chord[1:])]
        else:
            out.append((t, d, [chord[0], chord[2]]))
        t += d
    return out


def tune(fname, bpm, melody, chords, num, den=4, pickup=0.0):
    """The melody starts with `pickup` beats; the first bar is filled with rests."""
    bar = num * 4.0 / den
    lead = bar - pickup if pickup else 0.0
    rh = [(t + lead, d, p) for t, d, p in voice(melody.replace("|", " "))]
    lh = accompaniment(chords, bar if pickup else 0.0)
    write(fname + ".mid", fname[3:].split(" (")[0], bpm, rh, lh, num, den)


def song_pack():
    # Melody by Mildred and Patty Hill, 1893.
    tune("05 Happy Birthday (Hill)", 100,
         "C4:.75 C4:.25 | D4:1 C4:1 F4:1 | E4:2 C4:.75 C4:.25 | D4:1 C4:1 G4:1 | F4:2 C4:.75 C4:.25 | "
         "C5:1 A4:1 F4:1 | E4:1 D4:1 Bb4:.75 Bb4:.25 | A4:1 F4:1 G4:1 | F4:3",
         "F:3 | C:3 | C7:3 | F:3 | F:3 | Bb:3 | F:1 C7:2 | F:3", 3, pickup=1)
    tune("06 Amazing Grace (traditional)", 84,
         "D4:1 | G4:2 B4:.5 G4:.5 | B4:2 A4:1 | G4:2 E4:1 | D4:2 D4:1 | G4:2 B4:.5 G4:.5 | B4:2 A4:1 | D5:3 | "
         "D5:2 B4:1 | D5:2 B4:.5 G4:.5 | B4:2 A4:1 | G4:2 E4:1 | D4:2 D4:1 | G4:2 B4:.5 G4:.5 | B4:2 A4:1 | G4:3",
         "G:3 | G:3 | C:3 | G:3 | G:3 | Em:3 | D:3 | D7:3 | G:3 | G:3 | C:3 | G:3 | Em:3 | D7:3 | G:3", 3, pickup=1)
    tune("07 Auld Lang Syne (traditional)", 100,
         "D4:1 | G4:1.5 G4:.5 G4:1 B4:1 | A4:1.5 G4:.5 A4:1 B4:1 | G4:1.5 G4:.5 B4:1 D5:1 | E5:3 E5:1 | "
         "D5:1.5 B4:.5 B4:1 G4:1 | A4:1.5 G4:.5 A4:1 B4:1 | G4:1.5 E4:.5 E4:1 D4:1 | G4:3 E5:1 | "
         "D5:1.5 B4:.5 B4:1 G4:1 | A4:1.5 G4:.5 A4:1 E5:1 | D5:1.5 B4:.5 B4:1 D5:1 | E5:3 E5:1 | "
         "D5:1.5 B4:.5 B4:1 G4:1 | A4:1.5 G4:.5 A4:1 B4:1 | G4:1.5 E4:.5 E4:1 D4:1 | G4:4",
         "G:4 | D7:4 | G:4 | C:4 | G:4 | D7:4 | C:2 D7:2 | G:4 | G:4 | D7:4 | G:4 | C:4 | G:4 | D7:4 | C:2 D7:2 | G:4",
         4, pickup=1)
    tune("08 Lullaby (Brahms)", 80,
         "E4:.5 E4:.5 | G4:2 E4:.5 E4:.5 | G4:2 E4:.5 G4:.5 | C5:1 B4:1.5 A4:.5 | A4:1 G4:1 D4:.5 E4:.5 | "
         "F4:1 D4:1 D4:.5 E4:.5 | F4:2 D4:.5 F4:.5 | B4:.5 A4:.5 G4:1 B4:1 | C5:2 C4:.5 C4:.5 | "
         "C5:2 A4:.5 F4:.5 | G4:2 E4:.5 C4:.5 | F4:1 G4:1 A4:1 | G4:2 C4:.5 C4:.5 | "
         "C5:2 A4:.5 F4:.5 | G4:2 E4:.5 C4:.5 | F4:1 E4:1 D4:1 | C4:3",
         "C:3 | C:3 | C:3 | C:3 | G7:3 | G7:3 | G7:3 | C:3 | F:3 | C:3 | G7:3 | C:3 | F:3 | C:3 | G7:3 | C:3", 3, pickup=1)
    # The two voices of the original, slightly simplified.
    a = ("D5:1 G4:.5 A4:.5 B4:.5 C5:.5 D5:1 G4:1 G4:1 E5:1 C5:.5 D5:.5 E5:.5 F#5:.5 G5:1 G4:1 G4:1 "
         "C5:1 D5:.5 C5:.5 B4:.5 A4:.5 B4:1 C5:.5 B4:.5 A4:.5 G4:.5 ")
    rh = voice(a + "F#4:1 G4:.5 A4:.5 B4:.5 G4:.5 A4:3 " + a + "A4:1 B4:.5 A4:.5 G4:.5 F#4:.5 G4:3")
    lh = voice("G3+B3+D4:2 A3:1 B3:3 C4:3 B3:3 A3:3 G3:3 D4:1 B3:1 G3:1 D4:1 D3:.5 C4:.5 B3:.5 A3:.5 "
               "B3:2 A3:1 G3:1 B3:1 G3:1 C4:3 B3:1 C4:.5 B3:.5 A3:.5 G3:.5 A3:2 F#3:1 G3:2 B3:1 C4:1 D4:1 D3:1 G3:2 G2:1")
    write("09 Minuet in G (Petzold).mid", "Minuet in G", 104, rh, lh, 3, 4)

    tune("10 Silent Night - Stille Nacht (Gruber)", 84,
         "G4:1.5 A4:.5 G4:1 | E4:3 | G4:1.5 A4:.5 G4:1 | E4:3 | D5:2 D5:1 | B4:3 | C5:2 C5:1 | G4:3 | "
         "A4:2 A4:1 | C5:1.5 B4:.5 A4:1 | G4:1.5 A4:.5 G4:1 | E4:3 | A4:2 A4:1 | C5:1.5 B4:.5 A4:1 | G4:1.5 A4:.5 G4:1 | E4:3 | "
         "D5:2 D5:1 | F5:1.5 D5:.5 B4:1 | C5:3 | E5:3 | C5:1 G4:1 E4:1 | G4:1.5 F4:.5 D4:1 | C4:3",
         "C:3 | C:3 | C:3 | C:3 | G7:3 | G7:3 | C:3 | C:3 | F:3 | F:3 | C:3 | C:3 | F:3 | F:3 | C:3 | C:3 | "
         "G7:3 | G7:3 | C:3 | C:3 | C:3 | G7:3 | C:3", 3)
    a = "F4:.75 F4:.25 F4:1.5 G4:.5 | A4:.75 A4:.25 A4:1.5 A4:.5 | G4:.5 A4:.5 Bb4:1 E4:1 | "
    tune("11 O Tannenbaum - O Christmas Tree (traditional)", 92,
         "C4:.5 | " + a + "G4:1 F4:1 r:.5 C5:.5 | "
         "C5:.5 A4:.5 D5:1.5 C5:.5 | C5:.5 Bb4:.5 Bb4:1.5 Bb4:.5 | Bb4:.5 G4:.5 C5:1.5 Bb4:.5 | Bb4:.5 A4:.5 A4:1.5 C4:.5 | "
         + a + "G4:1 F4:2",
         "F:3 | F:3 | C7:3 | F:3 | F:3 | Gm:3 | C7:3 | F:3 | F:3 | F:3 | C7:3 | F:3", 3, pickup=.5)
    a = "D4:1 B4:1 A4:1 G4:1 | "
    b = "B4:1 B4:1 B4:2 | B4:1 B4:1 B4:2 | B4:1 D5:1 G4:1.5 A4:.5 | B4:4 | C5:1 C5:1 C5:1.5 C5:.5 | C5:1 B4:1 B4:1 B4:.5 B4:.5 | "
    tune("12 Jingle Bells (Pierpont)", 132,
         a + "D4:3 D4:.5 D4:.5 | " + a + "E4:4 | E4:1 C5:1 B4:1 A4:1 | F#4:4 | D5:1 D5:1 C5:1 A4:1 | B4:4 | "
         + a + "D4:4 | " + a + "E4:3 E4:1 | E4:1 C5:1 B4:1 A4:1 | D5:1 D5:1 D5:1 D5:1 | E5:1 D5:1 C5:1 A4:1 | G4:2 D5:2 | "
         + b + "B4:1 A4:1 A4:1 B4:1 | A4:2 D5:2 | " + b + "D5:1 D5:1 C5:1 A4:1 | G4:4",
         "G:4 | G:4 | G:4 | C:4 | Am:4 | D7:4 | D7:4 | G:4 | G:4 | G:4 | G:4 | C:4 | Am:4 | D7:4 | D7:4 | G:4 | "
         "G:4 | G:4 | G:4 | G:4 | C:4 | G:4 | A7:4 | D7:4 | G:4 | G:4 | G:4 | G:4 | C:4 | G:4 | D7:4 | G:4", 4)
    a = "G4:2 E4:1 G4:1 | G4:2 E4:1 G4:1 | F4:2 D4:1 F4:1 | "
    tune("13 Ihr Kinderlein kommet (Schulz)", 120,
         "G4:1 | " + a + "E4:3 G4:1 | " + a + "E4:3 E4:1 | D4:2 D4:1 D4:1 | F4:2 F4:1 F4:1 | E4:2 E4:1 E4:1 | A4:3 A4:1 | "
         "G4:2 G4:1 G4:1 | C5:2 G4:1 E4:1 | F4:2 D4:1 D4:1 | C4:4",
         "C:4 | C:4 | G7:4 | C:4 | C:4 | C:4 | G7:4 | C:4 | G:4 | G7:4 | C:4 | F:4 | C:4 | C:4 | G7:4 | C:4", 4, pickup=1)
    tune("14 We Wish You a Merry Christmas (traditional)", 130,
         "D4:1 | G4:1 G4:.5 A4:.5 G4:.5 F#4:.5 | E4:1 E4:1 E4:1 | A4:1 A4:.5 B4:.5 A4:.5 G4:.5 | F#4:1 D4:1 D4:1 | "
         "B4:1 B4:.5 C5:.5 B4:.5 A4:.5 | G4:1 E4:1 D4:.5 D4:.5 | E4:1 A4:1 F#4:1 | G4:2 D4:1 | "
         "G4:1 G4:1 G4:1 | F#4:2 F#4:1 | G4:1 F#4:1 E4:1 | D4:2 A4:1 | B4:1 A4:1 G4:1 | D5:1 D4:1 D4:.5 D4:.5 | "
         "E4:1 A4:1 F#4:1 | G4:3",
         "G:3 | C:3 | A7:3 | D:3 | B7:3 | Em:3 | C:1 D7:2 | G:3 | G:3 | D:3 | A7:3 | D:3 | G:3 | D:3 | C:1 D7:2 | G:3",
         3, pickup=1)
    tune("15 Joy to the World (Mason)", 120,
         "C5:2 B4:1.5 A4:.5 | G4:3 F4:1 | E4:2 D4:2 | C4:3 G4:1 | A4:3 A4:1 | B4:3 B4:1 | C5:4 | r:3 C5:1 | "
         "C5:1 B4:1 A4:1 G4:1 | G4:1.5 F4:.5 E4:1 C5:1 | C5:1 B4:1 A4:1 G4:1 | G4:1.5 F4:.5 E4:1 E4:1 | "
         "E4:1 E4:1 E4:1 E4:.5 F4:.5 | G4:3 F4:.5 E4:.5 | D4:1 D4:1 D4:1 D4:.5 E4:.5 | F4:3 E4:.5 D4:.5 | "
         "C4:1 C5:2 A4:1 | G4:1.5 F4:.5 E4:1 F4:1 | E4:2 D4:2 | C4:4",
         "C:2 G:2 | C:4 | C:2 G7:2 | C:4 | F:4 | G7:4 | C:4 | C:4 | C:4 | C:4 | C:4 | C:4 | C:4 | C:4 | G7:4 | G7:4 | "
         "C:2 F:2 | C:4 | C:2 G7:2 | C:4", 4)
    a = "C5:1.5 Bb4:.5 A4:1 G4:1 | F4:1 G4:1 A4:1 F4:1 | "
    b = a + "G4:.5 A4:.5 Bb4:.5 G4:.5 A4:1.5 G4:.5 | F4:1 E4:1 F4:2 | "
    tune("16 Deck the Halls (traditional)", 132,
         b + b + "G4:1.5 A4:.5 Bb4:1 G4:1 | A4:1.5 Bb4:.5 C5:1 G4:1 | A4:.5 B4:.5 C5:1 D5:.5 E5:.5 F5:1 | E5:1 D5:1 C5:2 | "
         + a + "D5:.5 D5:.5 D5:.5 D5:.5 C5:1.5 Bb4:.5 | A4:1 G4:1 F4:2",
         "F:4 | F:4 | C7:2 F:2 | C7:2 F:2 | F:4 | F:4 | C7:2 F:2 | C7:2 F:2 | C7:4 | F:2 C:2 | F:2 Dm:2 | G7:2 C:2 | "
         "F:4 | F:4 | Bb:2 F:2 | C7:2 F:2", 4)
    tune("17 O Come All Ye Faithful - Adeste fideles (Wade)", 108,
         "G4:1 | G4:2 D4:1 G4:1 | A4:2 D4:2 | B4:1 A4:1 B4:1 C5:1 | B4:2 A4:1 G4:1 | G4:2 F#4:1 E4:1 | F#4:1 G4:1 A4:1 B4:1 | "
         "F#4:2 E4:1.5 D4:.5 | D4:3 r:1 | D5:2 C5:1 B4:1 | C5:2 B4:2 | A4:1 B4:1 G4:1 A4:1 | F#4:1.5 E4:.5 D4:1 G4:1 | "
         "G4:1 F#4:1 G4:1 A4:1 | G4:2 D4:1 B4:1 | B4:1 A4:1 B4:1 C5:1 | B4:2 A4:1 B4:1 | C5:1 B4:1 A4:1 G4:1 | "
         "F#4:2 G4:1 C5:1 | B4:2 A4:1.5 G4:.5 | G4:4",
         "G:4 | D:4 | G:4 | G:2 D:2 | Em:2 A:2 | D:4 | A7:4 | D:4 | G:4 | C:2 G:2 | D:2 A7:2 | D:4 | G:4 | G:4 | G:4 | "
         "G:2 D:2 | D7:2 A7:2 | D:2 G:1 C:1 | G:2 D7:2 | G:4", 4, pickup=1)
    a = "C5:2 D5:1 | E5:1.5 F5:.5 E5:1 | D5:2 B4:1 | G4:1.5 A4:.5 B4:1 | "
    b = "G5:3 | G5:1.5 F#5:.5 E5:1 | D5:2 B4:1 | G4:1.5 A4:.5 B4:1 | "
    c = "C5:1.5 B4:.5 A4:1 | G#4:1.5 F#4:.5 G#4:1 | A4:3 | "
    d = "C5:2 A4:1 | A4:1.5 G#4:.5 A4:1 | B4:2 G#4:1 | E4:"
    tune("18 What Child Is This - Greensleeves (traditional)", 108,
         "A4:1 | " + a + d + "2 A4:1 | " + a + c + "A4:3 | " + b + d + "3 | " + b + c + "A4:3",
         "Am:3 | Am:3 | G:3 | G:3 | Am:3 | Am:3 | E:3 | E:3 | Am:3 | Am:3 | G:3 | G:3 | Am:3 | E7:3 | Am:3 | Am:3 | "
         "C:3 | C:3 | G:3 | G:3 | Am:3 | Am:3 | E:3 | E:3 | C:3 | C:3 | G:3 | G:3 | Am:3 | E7:3 | Am:3 | Am:3", 3, pickup=1)
    # 6/8: a bar is 3 quarter notes.
    a = "F#4:1.5 F#4:1 F#4:.5 | A4:2.5 A4:.5 | B4:1 B4:.5 G4:1 B4:.5 | D5:3 | "
    b = "A4:1.5 B4:1.5 | E4:1.5 A4:1.5 | B4:1 A4:.5 D5:1 F#4:.5 | "
    tune("19 O Holy Night (Adam)", 126,
         a + "A4:1 A4:.5 F#4:1 E4:.5 | D4:1.5 F#4:1 G4:.5 | A4:1.5 G4:1 E4:.5 | D4:3 | r:3 | "
         + a + "A4:1 A4:.5 G#4:1 F#4:.5 | C#5:1.5 A4:1 B4:.5 | C#5:1.5 D5:1 C#5:.5 | F#4:3 | r:2.5 A4:.5 | "
         + b + "B4:1.5 A4:1 A4:.5 | " + b + "A4:2.5 r:.5 | "
         "D5:3 | r:1.5 C#5:1 B4:.5 | C#5:3 | r:1.5 C#5:1.5 | E5:3 | r:1 B4:.5 B4:1 B4:.5 | D5:3 | r:2.5 D5:.5 | "
         "F#5:3 | E5:2.5 A4:.5 | D5:3 | r:1.5 C#5:1 B4:.5 | A4:3 | r:1 A4:.5 B4:1 A4:.5 | A4:3 | r:1.5 D5:1.5 | "
         "E5:3 | r:1.5 A4:1.5 | F#5:3 | E5:3 | D5:3 | C#5:1.5 D5:1 E5:.5 | D5:3",
         "D:3 | D:3 | G:3 | D:3 | D:3 | D:3 | A7:3 | D:3 | D:3 | D:3 | D:3 | G:3 | D:3 | D:3 | F#m:3 | C#7:3 | F#m:3 | F#m:3 | "
         "A:3 | A7:3 | D:3 | G:3 | A:3 | A7:3 | D:3 | D:3 | Bm:3 | Bm:3 | F#m:3 | F#m:3 | Em:3 | Em:3 | Bm:3 | Bm:3 | "
         "D:3 | A7:3 | D:3 | G:3 | D:3 | A7:3 | D:3 | D:3 | A7:3 | A7:3 | D:3 | A7:3 | D:3 | A7:3 | D:3", 6, 8)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    c_scale()
    twinkle()
    frere_jacques()
    ode_to_joy()
    fur_elise()
    song_pack()
