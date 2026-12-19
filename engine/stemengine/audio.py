"""WAV in/out. The app always hands us 44.1 kHz stereo float WAV, so no ffmpeg is needed."""
import os

import numpy as np
import soundfile as sf

SR = 44100


def read(path):
    """Return (frames, 2) float32 at 44.1 kHz."""
    data, sr = sf.read(path, dtype="float32", always_2d=True)
    if data.shape[1] == 1:
        data = np.repeat(data, 2, axis=1)
    elif data.shape[1] > 2:
        data = data[:, :2]
    if sr != SR:
        import librosa

        data = librosa.resample(data.T, orig_sr=sr, target_sr=SR).T.astype(np.float32)
    return np.ascontiguousarray(data)


def write(path, data):
    """Atomic write of (frames, 2) float32 WAV."""
    data = np.asarray(data, dtype=np.float32)
    if data.ndim == 1:
        data = np.stack([data, data], axis=1)
    if data.shape[0] == 2 and data.shape[1] != 2:
        data = data.T
    tmp = path + ".part.wav"
    sf.write(tmp, data, SR, subtype="FLOAT", format="WAV")
    os.replace(tmp, path)


def match_length(arr, n):
    """Trim or zero-pad (frames, 2) to n frames."""
    if arr.shape[0] == n:
        return arr
    if arr.shape[0] > n:
        return arr[:n]
    pad = np.zeros((n - arr.shape[0], arr.shape[1]), dtype=arr.dtype)
    return np.concatenate([arr, pad], axis=0)


def mono(data):
    return data.mean(axis=1) if data.ndim == 2 else data
