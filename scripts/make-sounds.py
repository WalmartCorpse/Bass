#!/usr/bin/env python3
"""make-sounds.py <out-dir> - (re)make the Bass sound theme.

Every sound is synthesized here from sine waves, noise and envelopes: no
samples, nothing copied, so the whole theme is original and GPL like the rest
of Bass. Output: <out-dir>/stereo/<event>.oga (Ogg Vorbis, 48 kHz, stereo),
named after the freedesktop sound naming spec so KDE and other apps find them.

Needs Python 3 and ffmpeg (with libvorbis). Run from the repo root:
    scripts/make-sounds.py packages/bass-branding/sounds/Bass
Tweak the recipes below and re-run to change a sound; or swap single sounds on
the installed system with `bass sound set <event> <file>`.
"""

import math
import os
import random
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

RATE = 48000


def env(n, attack, decay):
    """Attack (s) linear rise, then exponential decay with time constant decay (s)."""
    a = max(1, int(attack * RATE))
    return [i / a if i < a else math.exp(-(i - a) / (decay * RATE)) for i in range(n)]


def tone(freq, dur, attack=0.004, decay=0.15, harm=(1.0, 0.35, 0.12), glide=None):
    """A note: sum of harmonics, optional exponential pitch glide to `glide` Hz."""
    n = int(dur * RATE)
    e = env(n, attack, decay)
    out, phase = [], 0.0
    for i in range(n):
        f = freq if glide is None else freq * (glide / freq) ** (i / n)
        phase += 2 * math.pi * f / RATE
        s = sum(h * math.sin((k + 1) * phase) for k, h in enumerate(harm))
        out.append(s * e[i])
    return out


def noise(dur, decay, seed=7):
    r = random.Random(seed)
    n = int(dur * RATE)
    e = env(n, 0.001, decay)
    out, prev = [], 0.0
    for i in range(n):
        prev = 0.6 * prev + 0.4 * r.uniform(-1, 1)  # gentle low-pass
        out.append(prev * e[i])
    return out


def mix(*parts):
    """parts: (start_seconds, samples, gain)."""
    end = max(int(s * RATE) + len(x) for s, x, _ in parts)
    out = [0.0] * end
    for s, x, g in parts:
        o = int(s * RATE)
        for i, v in enumerate(x):
            out[o + i] += v * g
    return out


def bass_hit():
    """The Bass boot sound: a sub drop with a soft click and a fifth on top."""
    return mix((0, tone(110, 1.6, 0.003, 0.45, (1.0, 0.5, 0.2), glide=41), 1.0),
               (0, noise(0.03, 0.006), 0.25),
               (0.02, tone(165, 1.0, 0.01, 0.30, (0.6, 0.2)), 0.25))


def notes(seq, step, decay=0.18, harm=(1.0, 0.35, 0.12)):
    return mix(*[(i * step, tone(f, decay * 4, 0.004, decay, harm), 1.0) for i, f in enumerate(seq)])


A2, E3, A3, B3, Cs4, D4, E4, A4 = 110.0, 164.81, 220.0, 246.94, 277.18, 293.66, 329.63, 440.0

SOUNDS = {
    "desktop-login": (bass_hit, 0.89),
    "desktop-logout": (lambda: notes([E3, A2], 0.16, 0.25), 0.6),
    "dialog-information": (lambda: notes([A3, E4], 0.09), 0.5),
    "message-new-instant": (lambda: notes([E4, A4], 0.07, 0.12), 0.5),
    "message-attention": (lambda: notes([A3, Cs4, E4], 0.08, 0.12), 0.55),
    "dialog-warning": (lambda: notes([D4, D4], 0.14, 0.12), 0.55),
    "dialog-error": (lambda: mix((0, tone(A2, 0.5, 0.004, 0.12, (1.0, 0.6, 0.4, 0.3)), 1.0),
                                 (0, tone(116.54, 0.5, 0.004, 0.12, (1.0, 0.6, 0.4)), 0.8)), 0.6),
    "device-added": (lambda: tone(A2, 0.45, 0.004, 0.12, glide=A3), 0.6),
    "device-removed": (lambda: tone(A3, 0.45, 0.004, 0.12, glide=A2), 0.6),
    "audio-volume-change": (lambda: tone(A4, 0.12, 0.002, 0.025, (1.0, 0.2)), 0.45),
    "camera-shutter": (lambda: mix((0, noise(0.08, 0.012, 3), 1.0), (0.07, noise(0.08, 0.015, 4), 0.7)), 0.6),
    "completion-success": (lambda: notes([A3, Cs4, E4, A4], 0.07, 0.14), 0.55),
    "bell": (lambda: tone(E4, 0.6, 0.002, 0.14, (1.0, 0.25, 0.3, 0.1)), 0.5),
    "theme-demo": (lambda: mix((0, bass_hit(), 1.0), (0.5, notes([A3, Cs4, E4, A4], 0.09, 0.16), 0.5)), 0.89),
}


def write_wav(path, samples, peak):
    m = max(1e-9, max(abs(v) for v in samples))
    k = peak / m
    fade = int(0.01 * RATE)  # 10 ms fade-out so nothing clicks at the end
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        frames = bytearray()
        n = len(samples)
        for i, v in enumerate(samples):
            g = min(1.0, (n - i) / fade)
            s = int(max(-1.0, min(1.0, v * k * g)) * 32767)
            frames += struct.pack("<hh", s, s)
        w.writeframes(bytes(frames))


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    if not shutil.which("ffmpeg"):
        print("ffmpeg is needed (with libvorbis)", file=sys.stderr)
        return 1
    out = os.path.join(sys.argv[1], "stereo")
    os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name, (make, peak) in SOUNDS.items():
            wav = os.path.join(tmp, name + ".wav")
            write_wav(wav, make(), peak)
            subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-c:a", "libvorbis",
                            "-q:a", "5", "-map_metadata", "-1", "-fflags", "+bitexact",
                            os.path.join(out, name + ".oga")], check=True)
            print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main())
