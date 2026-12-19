"""Encode a rendered WAV to MP3 (macOS can read MP3 but has no encoder of its own).

Uses LAME through the lameenc package (LGPL-3.0, installed as a separate library).
"""
import os

import numpy as np
import soundfile as sf

from . import events


def _id3_title(title):
    """A minimal ID3v2.3 tag with the title (TIT2) and the encoder (TSSE)."""
    def frame(fid, text):
        body = b"\x01" + b"\xff\xfe" + text.encode("utf-16-le")  # UTF-16 with BOM
        return fid.encode("ascii") + len(body).to_bytes(4, "big") + b"\x00\x00" + body

    frames = frame("TIT2", title) + frame("TSSE", "Unweave")
    n = len(frames)
    size = bytes([(n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F])  # syncsafe
    return b"ID3\x03\x00\x00" + size + frames


def to_mp3(input_path, out_path, bitrate=320, title=None):
    import lameenc

    data, sr = sf.read(input_path, dtype="float32", always_2d=True)
    channels = min(2, data.shape[1])
    pcm = (np.clip(data[:, :channels], -1.0, 1.0) * 32767.0).astype("<i2")
    enc = lameenc.Encoder()
    enc.set_bit_rate(int(bitrate))
    enc.set_in_sample_rate(int(sr))
    enc.set_channels(channels)
    enc.set_quality(2)  # 2 = high quality, slower
    events.stage("encode", "Making the MP3", 1, 1)
    chunk = sr * 10
    parts = []
    for i in range(0, len(pcm), chunk):
        parts.append(enc.encode(pcm[i:i + chunk].tobytes()))
        events.progress(min(1.0, (i + chunk) / max(1, len(pcm))))
    parts.append(enc.flush())
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    tmp = out_path + ".part"
    with open(tmp, "wb") as f:
        if title:
            f.write(_id3_title(title))
        for p in parts:
            f.write(p)
    os.replace(tmp, out_path)
    events.emit("done", mp3=out_path, seconds=round(len(pcm) / sr, 2), bitrate=int(bitrate))
    return out_path
