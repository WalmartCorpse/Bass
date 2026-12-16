#!/usr/bin/env python3
"""sndinfo.py <file> - facts about a sound file for the bats tests, as JSON.

Decodes with ffmpeg (the tool scripts/make-sounds.py already needs) to 32-bit
float PCM and measures it with numpy:
  codec            codec name ffprobe reports (vorbis for the Bass theme)
  rate, channels   as decoded
  duration         seconds
  peak_dbfs        highest sample, dBFS
  spectral_peak_hz frequency of the strongest FFT bin above 20 Hz (Hann window)
  band_db          {"lo-hi": dB}: energy in each band relative to the whole sound
Exit 3 if ffmpeg/ffprobe or numpy is missing (the test skips).
"""

import json
import shutil
import subprocess
import sys

try:
    import numpy as np
except ImportError:
    sys.exit(3)

BANDS = ((20, 150), (150, 1000), (1000, 20000))


def main():
    path = sys.argv[1]
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        return 3
    probe = json.loads(subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
         "stream=codec_name,sample_rate,channels", "-of", "json", path],
        check=True, capture_output=True).stdout)["streams"][0]
    rate, ch = int(probe["sample_rate"]), int(probe["channels"])
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-acodec", "pcm_f32le", "-"],
                         check=True, capture_output=True).stdout
    x = np.frombuffer(raw, dtype="<f4").reshape(-1, ch).astype(np.float64)
    peak = float(np.max(np.abs(x))) if x.size else 0.0
    mono = x.mean(axis=1)
    spec = np.abs(np.fft.rfft(mono * np.hanning(len(mono)))) ** 2
    freqs = np.fft.rfftfreq(len(mono), 1.0 / rate)
    audible = freqs >= 20
    total = float(spec[audible].sum()) or 1e-30
    out = {
        "codec": probe["codec_name"],
        "rate": rate,
        "channels": ch,
        "duration": len(mono) / rate,
        "peak_dbfs": 20 * np.log10(max(peak, 1e-12)),
        "spectral_peak_hz": float(freqs[audible][np.argmax(spec[audible])]),
        "band_db": {f"{lo}-{hi}": 10 * np.log10(max(float(spec[(freqs >= lo) & (freqs < hi)].sum()), 1e-30) / total)
                    for lo, hi in BANDS},
    }
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
