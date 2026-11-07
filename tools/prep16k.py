"""Decode clips to 16 kHz mono exactly as the orukeet pip package does (PyAV s16 resampler / 32768).
Writes NAME.f32 (raw float32) and NAME.wav (16-bit PCM, same samples)."""
import sys, wave, numpy as np
from pathlib import Path
from orukeet.audio import windows
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
for spec in sys.argv[2:]:
    name, path = spec.split('=', 1)
    parts = list(windows(path))
    assert len(parts) == 1, (path, len(parts))
    x = parts[0][1].astype(np.float32)
    x.tofile(out / f'{name}.f32')
    with wave.open(str(out / f'{name}.wav'), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
        w.writeframes(np.round(x * 32768).astype('<i2').tobytes())
    print(name, len(x))
