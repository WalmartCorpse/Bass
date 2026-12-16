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


A1, A2, E3, A3, B3, Cs4, D4, E4, A4 = 55.0, 110.0, 164.81, 220.0, 246.94, 277.18, 293.66, 329.63, 440.0


def ring(partials, dur, attack=0.006, bend=None):
    """A struck, ringing note. partials: (freq, gain, decay_s); each partial
    rings down on its own (higher ones faster, like a real string or bar).
    Raised-cosine attack so even a 55 Hz wave starts without a click.
    bend: (cents, seconds) the pitch starts this much sharp and settles."""
    n = int(dur * RATE)
    a = max(1, int(attack * RATE))
    out = [0.0] * n
    for freq, gain, decay in partials:
        phase = 0.0
        for i in range(n):
            f = freq
            if bend is not None:
                f *= 2 ** (bend[0] / 1200 * math.exp(-i / (bend[1] * RATE)))
            phase += 2 * math.pi * f / RATE
            out[i] += gain * math.sin(phase) * math.exp(-i / (decay * RATE))
    for i in range(a):
        out[i] *= 0.5 - 0.5 * math.cos(math.pi * i / a)
    return out


def soft(x, fade=0.06):
    """Cosine fade over the last `fade` s, so a part that stops before it has
    rung out ends without a click (even inside a mix)."""
    n, f = len(x), int(fade * RATE)
    return [v * (0.5 - 0.5 * math.cos(math.pi * min(1.0, (n - i) / f))) for i, v in enumerate(x)]


# Bass events (1.3). One family with the theme: A major / open fifths, a sub
# underneath anything about power, short and soft-edged. Every part goes
# through soft() so nothing clicks where it stops.

def boost_on():
    """Power up: a sub sweeping up an octave (A1 to A2), then fifth and octave."""
    return mix((0, soft(tone(A1, 0.75, 0.006, 0.24, (1.0, 0.5, 0.2), glide=A2)), 1.0),
               (0.10, soft(tone(E3, 0.6, 0.004, 0.15, (1.0, 0.3, 0.1))), 0.30),
               (0.20, soft(tone(A3, 0.7, 0.004, 0.20, (1.0, 0.3, 0.1))), 0.35))


def boost_off():
    """The mirror: octave and fifth back down, the sub settling an octave lower."""
    return mix((0, soft(tone(A3, 0.5, 0.004, 0.12, (1.0, 0.3, 0.1))), 0.30),
               (0.09, soft(tone(E3, 0.5, 0.004, 0.12, (1.0, 0.3, 0.1))), 0.30),
               (0.18, soft(tone(A2, 0.8, 0.006, 0.22, (1.0, 0.45, 0.15), glide=A1)), 1.0))


def show_mode():
    """Show Mode: house to half, cue GO. A low A swells in under an open
    A-sus2 chord rolled upward (E3 B3 E4), ringing like a stage bell."""
    bell = (1.0, 0.2, 0.15, 0.05)
    return mix((0, soft(tone(A2, 1.6, 0.03, 0.40, (1.0, 0.4, 0.12))), 0.8),
               (0.06, soft(tone(E3, 1.4, 0.004, 0.32, bell)), 0.35),
               (0.14, soft(tone(B3, 1.3, 0.004, 0.30, bell)), 0.30),
               (0.22, soft(tone(E4, 1.2, 0.004, 0.28, bell)), 0.28))


def game_start():
    """Ready, go: a short kick (sub drop with a click), then A3 and an A power
    chord on top."""
    return mix((0, soft(tone(A2, 0.45, 0.002, 0.11, (1.0, 0.4), glide=45)), 1.0),
               (0, soft(noise(0.02, 0.004, 11), 0.01), 0.18),
               (0.09, soft(tone(A3, 0.5, 0.004, 0.10, (1.0, 0.3, 0.1))), 0.35),
               (0.18, soft(tone(E4, 0.7, 0.004, 0.16, (1.0, 0.25, 0.08))), 0.28),
               (0.18, soft(tone(A4, 0.7, 0.004, 0.16, (1.0, 0.2))), 0.22))


def replay_saved():
    """Clip saved: a soft tape-stop tick, then A4 settling to E4 (it's kept).
    Quiet and short, it plays mid-game."""
    return mix((0, soft(noise(0.03, 0.005, 5), 0.01), 0.25),
               (0.02, soft(tone(A4, 0.35, 0.003, 0.06, (1.0, 0.2))), 0.6),
               (0.10, soft(tone(E4, 0.5, 0.003, 0.11, (1.0, 0.25, 0.08))), 0.7))


def voice_ok():
    """The low bass ding ("I heard you"): A1 55 Hz with a soft octave (110 Hz)
    and a starting bend, down 40 dB at 600 ms. A quiet A3 overtone and a short
    A5 tine give small speakers that can't play 55 Hz something to show."""
    return soft(ring(((A1, 1.0, 0.13),          # fundamental, -40 dB at 0.6 s
                      (A2, 0.35, 0.10),         # soft octave partial
                      (A3, 0.14, 0.06),         # for small speakers
                      (880.0, 0.04, 0.012)),    # tine: the "d" of the ding
                     0.7, attack=0.006, bend=(60, 0.03)))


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
    # Bass's own events (played by `bass`, not by KDE): see lib/sound.sh.
    "bass-boost-on": (boost_on, 0.6),
    "bass-boost-off": (boost_off, 0.5),
    "bass-show-mode": (show_mode, 0.55),
    "bass-game-start": (game_start, 0.55),
    "bass-replay-saved": (replay_saved, 0.42),
    "bass-voice-ok": (voice_ok, 0.5),  # -6 dBFS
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
