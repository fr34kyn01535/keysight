"""Fetches piano pieces from the Mutopia Project and writes them as practice songs.

Only pieces the Mutopia Project lists as public domain are taken; anything else stops the script.
The notes stay as they are. Changed are: one track per hand, bars that start on the bar line when
the piece begins with an upbeat, a usual tempo where the file has none, a marker "Short" in long
pieces, and a softer left hand where the file has no dynamics.

Usage: python import_mutopia.py [folder for downloads]
       (writes into ../songs and the list of sources ../songs/MUTOPIA.txt)
"""
import html
import os
import re
import struct
import sys
import tempfile
import time
import urllib.request

from make_songs import vlq

SITE = "https://www.mutopiaproject.org/"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "songs")

# Mutopia number, title, and where needed: upbeat in quarter notes, tempo in quarter notes per minute.
PIECES = {
    "Easy pieces": [
        (202, "Candour (Burgmuller)"),
        (203, "Arabesque (Burgmuller)"),
        (218, "Pastorale (Burgmuller)"),
        (214, "Innocence (Burgmuller)"),
        (215, "Progress (Burgmuller)"),
        (216, "The Clear Stream (Burgmuller)"),
        (217, "Gracefulness (Burgmuller)"),
        (220, "The Hunt (Burgmuller)", 0.5),
        (221, "Tender Flower (Burgmuller)"),
        (222, "The Wagtail (Burgmuller)"),
        (223, "The Farewell (Burgmuller)", 1.5),
        (224, "Consolation (Burgmuller)"),
        (225, "Styrienne (Burgmuller)"),
        (227, "Ballade (Burgmuller)"),
        (2032, "Morning Prayer (Tchaikovsky)"),
        (1806, "March of the Wooden Soldiers (Tchaikovsky)"),
        (2080, "Old French Song (Tchaikovsky)", 0.5),
        (354, "Of Foreign Lands and Peoples (Schumann)"),
    ],
    "Baroque": [
        (75, "Minuet in G, original (Petzold)"),
        (76, "Minuet in G minor (Petzold)"),
        (74, "Minuet in F (anonymous)"),
        (79, "Musette in D (anonymous)"),
        (5, "Prelude in C (Bach)"),
        (4, "Fugue in C (Bach)"),
        (550, "Prelude in C minor (Bach)"),
        (67, "Invention no. 4 (Bach)"),
        (61, "Invention no. 8 (Bach)"),
        (59, "Invention no. 13 (Bach)"),
        (72, "Invention no. 14 (Bach)"),
        (407, "Les Sauvages (Rameau)"),
        (487, "Tambourin (Rameau)", 2, 140),
    ],
    "Classical": [
        (295, "Pathetique, 2nd movement (Beethoven)"),
        (296, "Pathetique, 3rd movement (Beethoven)", 1.5),
        (299, "Pathetique, 1st movement (Beethoven)"),
        (937, "Appassionata, 3rd movement (Beethoven)"),
        (776, "Sonata no. 20, 1st movement (Beethoven)"),
        (777, "Sonata no. 20, 2nd movement (Beethoven)", 1),
        (498, "Rage over a Lost Penny (Beethoven)"),
        (108, "Turkish March (Mozart)", 1, 126),
        (614, "Sonata in A, theme (Mozart)"),
        (232, "Sonatina op. 20 no. 1, 1st movement (Kuhlau)"),
        (234, "Sonatina op. 20 no. 1, 3rd movement (Kuhlau)", 0.5),
    ],
    "Romantic": [
        (468, "Prelude in E minor (Chopin)", 1),
        (470, "Prelude in A (Chopin)", 1, 80),
        (471, "Raindrop Prelude (Chopin)"),
        (472, "Prelude in C minor (Chopin)"),
        (483, "Minute Waltz (Chopin)"),
        (511, "Waltz in B minor (Chopin)", 1),
        (1693, "Fantaisie-Impromptu (Chopin)"),
        (743, "Revolutionary Etude (Chopin)"),
        (489, "Aeolian Harp Etude (Chopin)", 1),
        (926, "Black Key Etude (Chopin)"),
        (504, "Dreaming - Traumerei (Schumann)", 1),
        (794, "Waltz in A flat (Brahms)"),
        (535, "Intermezzo in A (Brahms)", 1),
        (1023, "Moment musical no. 3 (Schubert)"),
        (1551, "Impromptu in E flat (Schubert)", 1),
        (1552, "Impromptu in A flat (Schubert)"),
        (1741, "Venetian Boat Song (Mendelssohn)", 0.5),
        (1888, "In the Hall of the Mountain King (Grieg)"),
        (2014, "March of the Dwarfs (Grieg)"),
        (781, "Wedding Day at Troldhaugen (Grieg)"),
        (1171, "January (Tchaikovsky)"),
        (37, "Gymnopedie no. 1 (Satie)"),
        (38, "Gymnopedie no. 2 (Satie)"),
        (39, "Gymnopedie no. 3 (Satie)"),
        (1778, "Clair de Lune (Debussy)"),
        (1777, "Arabesque no. 1 (Debussy)", 0, 108),
    ],
    "Ragtime": [
        (263, "The Entertainer (Joplin)"),
        (23, "Maple Leaf Rag (Joplin)", 0.5, 96),
        (352, "The Easy Winners (Joplin)", 0, 76),
        (1540, "Elite Syncopations (Joplin)", 0, 80),
        (1899, "Pineapple Rag (Joplin)"),
        (335, "Peacherine Rag (Joplin)"),
        (482, "Solace (Joplin)"),
        (463, "Bethena (Joplin)"),
        (369, "The St. Louis Rag (Turpin)"),
        (626, "The Stars and Stripes Forever (Sousa)"),
        (625, "The Liberty Bell (Sousa)"),
    ],
}


def fetch(url, path):
    if not os.path.exists(path):
        request = urllib.request.Request(url, headers={"User-Agent": "KeySight song import"})
        with urllib.request.urlopen(request, timeout=60) as r:
            data = r.read()
        with open(path, "wb") as f:
            f.write(data)
        time.sleep(0.3)
    with open(path, "rb") as f:
        return f.read()


def read_vlq(b, p):
    v = 0
    while True:
        c = b[p]
        p += 1
        v = v << 7 | c & 127
        if c < 128:
            return v, p


def read_midi(b):
    """-> ticks per quarter, tracks: [{notes: [[start, end, pitch, velocity]], meta: [(tick, type, data)], pedal: [(tick, value)]}]"""
    head, _, _, tpq = struct.unpack(">IHHH", b[4:14])
    pos = 8 + head
    tracks = []
    while pos + 8 <= len(b):
        size = struct.unpack(">I", b[pos + 4:pos + 8])[0]
        d = b[pos + 8:pos + 8 + size]
        pos += 8 + size
        t = {"notes": [], "meta": [], "pedal": []}
        held = {}
        q = tick = status = 0
        while q < len(d):
            dt, q = read_vlq(d, q)
            tick += dt
            if d[q] == 0xFF:
                kind = d[q + 1]
                n, q = read_vlq(d, q + 2)
                t["meta"].append((tick, kind, d[q:q + n]))
                q += n
                continue
            if d[q] in (0xF0, 0xF7):
                n, q = read_vlq(d, q + 1)
                q += n
                continue
            if d[q] & 0x80:
                status = d[q]
                q += 1
            if status & 0xF0 in (0xC0, 0xD0):
                q += 1
                continue
            a, v = d[q], d[q + 1]
            q += 2
            key = (status & 15, a)
            if status & 0xF0 == 0x90 and v:
                n = [tick, None, a, v]
                t["notes"].append(n)
                held.setdefault(key, []).append(n)
            elif status & 0xF0 in (0x80, 0x90):
                if held.get(key):
                    held[key].pop(0)[1] = tick
            elif status & 0xF0 == 0xB0 and a == 64:
                t["pedal"].append((tick, v))
        for n in t["notes"]:
            if n[1] is None:
                n[1] = tick
        tracks.append(t)
    return tpq, tracks


def one_key_once(notes, tpq):
    """Two voices of one hand on the same key: struck together it is one note, otherwise the
    first one ends when the key is struck again."""
    last = {}
    out = []
    for n in sorted(notes, key=lambda n: (n[0], n[2], -n[1])):
        prev = last.get(n[2])
        if prev and n[0] - prev[0] < tpq // 32:
            prev[1] = max(prev[1], n[1])
            continue
        if prev and prev[1] > n[0]:
            prev[1] = n[0]
        last[n[2]] = n
        out.append(n)
    return out


def seconds(tempo, tpq, tick):
    sec = last = 0
    us = 500000
    for at, value in tempo:
        if at >= tick:
            break
        sec += (at - last) * us / 1e6 / tpq
        last, us = at, value
    return sec + (tick - last) * us / 1e6 / tpq


def short_end(notes, tempo, tpq, bar):
    """A bar line after 30 to 70 seconds, where the fewest notes sound on; ends of eight or four bars first."""
    best = None
    for k in range(4, notes[-1][0] // bar):
        t = k * bar
        if not 30 <= seconds(tempo, tpq, t) <= 70:
            continue
        over = sum(1 for n in notes if n[0] < t - tpq // 16 and n[1] > t + tpq // 16)
        score = (over + (0 if k % 8 == 0 else 1 if k % 4 == 0 else 3), abs(seconds(tempo, tpq, t) - 50))
        if best is None or score < best[0]:
            best = (score, t)
    return best[1] if best else None


def chunk(events):
    data = b""
    last = 0
    for tick, msg in sorted(events, key=lambda e: (e[0], e[1][0] & 0xF0 == 0x90)):   # notes off first
        data += vlq(tick - last) + msg
        last = tick
    data += b"\x00\xff\x2f\x00"
    return b"MTrk" + struct.pack(">I", len(data)) + data


def convert(b, title, upbeat=0, bpm=0):
    tpq, tracks = read_midi(b)
    meta = sorted((m for t in tracks for m in t["meta"]), key=lambda m: m[0])
    with_notes = [t for t in tracks if t["notes"]]
    with_notes.sort(key=lambda t: -sum(n[2] for n in t["notes"]) / len(t["notes"]))
    if len(with_notes) not in (2, 4):
        raise SystemExit(f"{title}: {len(with_notes)} tracks with notes, expected one or two per hand")
    half = len(with_notes) // 2
    hands = [one_key_once([n for t in ts for n in t["notes"]], tpq) for ts in (with_notes[:half], with_notes[half:])]
    # The same key in both hands at once can only be struck once.
    struck = {(n[0], n[2]) for n in hands[0]}
    hands[1] = [n for n in hands[1] if (n[0], n[2]) not in struck]

    # The app knows one time signature per piece: the one that lasts longest.
    signs = [(m[0], m[2]) for m in meta if m[1] == 0x58] or [(0, b"\x04\x02\x18\x08")]
    ends = [t for t, _ in signs[1:]] + [max(n[1] for h in hands for n in h)]
    lasts = {}
    for (t, data), end in zip(signs, ends):
        lasts[data] = lasts.get(data, 0) + end - t
    sig = max(lasts, key=lasts.get)
    bar = tpq * 4 * sig[0] >> sig[1]
    shift = bar - round(upbeat * tpq) if upbeat else 0
    tempo = [(m[0] + shift if m[0] else 0, int.from_bytes(m[2], "big")) for m in meta if m[1] == 0x51] or [(0, 500000)]
    if bpm:
        factor = 60e6 / bpm / tempo[0][1]
        tempo = [(t, round(us * factor)) for t, us in tempo]
    flat = len({n[3] for h in hands for n in h}) == 1
    for h, hand in enumerate(hands):
        for n in hand:
            n[0] += shift
            n[1] += shift
            if flat:
                n[3] = (84, 66)[h]

    name = title.encode()
    source = b"Source: Mutopia Project"
    first = [(0, b"\xff\x03" + vlq(len(name)) + name), (0, b"\xff\x01" + vlq(len(source)) + source), (0, b"\xff\x58\x04" + sig)]
    first += [(0, b"\xff\x59\x02" + m[2]) for m in meta if m[1] == 0x59][:1]
    first += [(t, b"\xff\x51\x03" + us.to_bytes(3, "big")) for t, us in tempo]
    notes = sorted(n for h in hands for n in h)
    if seconds(tempo, tpq, notes[-1][1]) > 100:
        end = short_end(notes, tempo, tpq, bar)
        if end:
            first.append((end, b"\xff\x06\x05Short"))
    first += [(t + shift, bytes([0xB0, 64, v])) for track in tracks for t, v in track["pedal"]]
    out = b"MThd" + struct.pack(">IHHH", 6, 1, 3, tpq) + chunk(first)
    for h, hand in enumerate(hands):
        out += chunk([(n[0], bytes([0x90 | h, n[2], n[3]])) for n in hand]
                     + [(max(n[1], n[0] + 1), bytes([0x80 | h, n[2], 0])) for n in hand])
    return out


def main():
    cache = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp()
    os.makedirs(cache, exist_ok=True)
    number = 20   # make_songs.py uses 00 to 19
    sources = ["Pieces from the Mutopia Project, https://www.mutopiaproject.org/",
               "All of them were put into the public domain by the people who typeset them. Thank you!",
               "Changes: see tools/import_mutopia.py.", ""]
    for category, pieces in PIECES.items():
        os.makedirs(os.path.join(OUT, category), exist_ok=True)
        for no, title, *more in pieces:
            page = fetch(f"{SITE}cgibin/piece-info.cgi?id={no}", os.path.join(cache, f"{no}.html")).decode("utf-8", "replace")
            text = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]*>", " ", page)))
            if not re.search(r"Copyright: Public Domain", text):
                raise SystemExit(f"{no} {title}: not public domain")
            link = re.search(r'href="([^"]+\.mid)"', page)[1].replace("http://", "https://")
            midi = convert(fetch(link, os.path.join(cache, f"{no}.mid")), title, *more)
            with open(os.path.join(OUT, category, f"{number} {title}.mid"), "wb") as f:
                f.write(midi)
            ref = re.search(r"Mutopia-[\d/]+-\d+", text)[0]
            who = re.search(r"Maintainer: (.*?)(?: \S+ \(at\)| Disclaimer| $)", text)
            sources.append(f"{number} {title}: {ref}, typeset by {who[1].strip()}")
            number += 1
    with open(os.path.join(OUT, "MUTOPIA.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(sources) + "\n")
    print(number - 20, "pieces")


if __name__ == "__main__":
    main()
