"""Makes the piano samples in ../piano from the Salamander Grand Piano V3.

Usage:  python make_piano.py <folder with the original files A0v1.flac ... C8v16.flac>
Recordings: Alexander Holm, CC BY 3.0, https://github.com/sfzinstruments/SalamanderGrandPiano
Only the velocity layers 3, 7, 11 and 15 are used. Needs numpy and ffmpeg.
Output: <MIDI note>_<velocity>.oga (Ogg Vorbis; Godot would try to import .ogg)
"""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

RATE = 48000
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "piano")
LAYERS = {3: 36, 7: 54, 11: 85, 15: 117}   # layer -> velocity in the middle of its range
NAMES = {"C": 0, "D#": 3, "F#": 6, "A": 9}
MAX_SECONDS = 12
GAIN = 0.8


def convert(job):
    src, note, vel = job
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", src, "-f", "f32le", "-ac", "2", "-ar", str(RATE), "-"],
                         capture_output=True, check=True).stdout
    buf = np.frombuffer(raw, np.float32).reshape(-1, 2).copy()
    level = np.abs(buf).max(axis=1)
    # Cut the silence before the attack: it would only add delay.
    start = max(0, np.flatnonzero(level > level.max() * 0.03)[0] - 48)
    end = min(np.flatnonzero(level > 0.0006)[-1], start + RATE * MAX_SECONDS)
    buf = buf[start:end] * GAIN
    buf[:48] *= np.linspace(0, 1, 48, dtype=np.float32)[:, None]
    fade = min(len(buf) // 3, RATE * 3)
    buf[-fade:] *= np.linspace(1, 0, fade, dtype=np.float32)[:, None] ** 2
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "f32le", "-ar", str(RATE), "-ac", "2", "-i", "-",
                    "-c:a", "libvorbis", "-q:a", "4", "-f", "ogg", os.path.join(OUT, "%d_%d.oga" % (note, vel))],
                   input=buf.tobytes(), check=True)


def main(src):
    os.makedirs(OUT, exist_ok=True)
    jobs = []
    for octave in range(9):
        for name, semitone in NAMES.items():
            note = 12 * (octave + 1) + semitone
            if 21 <= note <= 108:
                for layer, vel in LAYERS.items():
                    jobs.append((os.path.join(src, "%s%dv%d.flac" % (name, octave, layer)), note, vel))
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(convert, jobs))
    print(len(jobs), "samples")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
