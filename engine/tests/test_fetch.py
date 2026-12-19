"""The YouTube download step: reading the audio, the single-video rule, live streams, plain-English errors.

    engine/.venv/bin/python engine/tests/test_fetch.py

Nothing is downloaded: the audio test uses an Opus file made here.
"""
import io
import os
import sys
import tempfile

import av
import numpy as np
import soundfile as sf

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from stemengine import events  # noqa: E402
from stemengine import fetch  # noqa: E402

events._out = io.StringIO()  # keep the engine's event lines out of the test output


def make_opus(path, seconds=2.0, rate=48000):
    """A stereo sine in WebM/Opus, like YouTube's best audio stream."""
    out = av.open(path, "w", format="webm")
    s = out.add_stream("libopus", rate=rate, layout="stereo")
    t = np.arange(int(seconds * rate)) / rate
    tone = (0.3 * np.sin(2 * np.pi * 440 * t)).astype(np.float32)
    pcm = np.stack([tone, tone])
    for i in range(0, pcm.shape[1], 960):
        frame = av.AudioFrame.from_ndarray(np.ascontiguousarray(pcm[:, i:i + 960]), format="fltp", layout="stereo")
        frame.sample_rate = rate
        for packet in s.encode(frame):
            out.mux(packet)
    for packet in s.encode(None):
        out.mux(packet)
    out.close()


def test_decode_opus_fixture():
    with tempfile.TemporaryDirectory() as d:
        src, dest = os.path.join(d, "source.webm"), os.path.join(d, "source.wav")
        make_opus(src)
        seconds = fetch.decode_to_wav(src, dest)
        assert abs(seconds - 2.0) < 0.05, seconds
        info = sf.info(dest)
        assert info.samplerate == 48000 and info.channels == 2, (info.samplerate, info.channels)
        assert abs(info.duration - 2.0) < 0.05, info.duration
        data, _ = sf.read(dest, dtype="float32")
        assert 0.25 < np.abs(data).max() < 0.35, np.abs(data).max()  # the tone, not silence or clipping


def test_js_runtime():
    assert fetch.js_runtime([]) is None
    node = os.path.expanduser("~/.local/node/bin/node")
    if os.path.exists(node):
        assert fetch.js_runtime([node]) == ("node", node)
    assert fetch.js_runtime(["/nonexistent/node"]) is None


def test_options_single_video():
    o = fetch.ydl_options("/tmp/x", ("node", "/n"))
    assert o["noplaylist"] is True
    assert o["format"] == fetch.FORMAT
    assert o["outtmpl"]["default"].startswith("/tmp/x/source.")
    assert o["ignoreerrors"] is False, o["ignoreerrors"]  # a bad video must raise, not come back empty


def test_check_playable():
    for info in ({"is_live": True}, {"live_status": "is_upcoming"}, {"live_status": "is_live"}):
        try:
            fetch.check_playable(info)
            assert False, f"{info} should be refused"
        except fetch.FetchError as e:
            assert "live" in str(e).lower() or "premiere" in str(e).lower(), str(e)
    fetch.check_playable({"live_status": "was_live", "duration": 60})  # a finished stream is fine
    fetch.check_playable({"live_status": "not_live", "duration": 200})
    try:  # past ~3 h 23 min the library's WAV header can't hold the size, so long ones are refused before downloading
        fetch.check_playable({"live_status": "was_live", "duration": 4 * 3600})
        assert False, "a 4-hour stream should be refused"
    except fetch.FetchError as e:
        assert "3 hours" in str(e), str(e)
    fetch.check_playable({"live_status": "was_live", "duration": 2.9 * 3600})


def test_friendly_errors():
    cases = [
        ("ERROR: [youtube] abc: Private video. Sign in if you've been granted access", "private"),
        ("ERROR: [youtube] abc: Sign in to confirm your age. This video may be inappropriate", "age"),
        ("ERROR: unable to download video data: HTTP Error 403: Forbidden", "update"),
        ("ERROR: [youtube] abc: Requested format is not available", "update"),
        ("ERROR: [youtube] abc: Sign in to confirm you're not a bot", "sign"),
        ("ERROR: [youtube] abc: Video unavailable", "removed"),
        ("ERROR: [youtube] Zq9xNotReal0: This video is unavailable", "removed"),  # seen on a made-up id
        ("ERROR: [youtube] abc: Incomplete YouTube ID abc", "link"),
        ("ERROR: [youtube] abc: This content isn't available, try again later. The current session has been rate-limited by YouTube for up to an hour. It is recommended to use `-t sleep`", "hour"),  # yt-dlp _video.py wording
    ]
    for text, word in cases:
        msg = fetch.friendly_error(text)
        assert word in msg.lower(), (text, msg)
        assert "ERROR:" not in msg and "[youtube]" not in msg, msg
        assert "-t sleep" not in msg and "github" not in msg, msg  # no command-line advice


class FakeYDL:
    """Stands in for yt_dlp.YoutubeDL: no network. Writes an Opus file where yt-dlp would."""

    meta = {}

    def __init__(self, opts):
        self.out = opts["outtmpl"]["default"].replace("%(ext)s", "webm")

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def extract_info(self, url, download=False):
        return dict(FakeYDL.meta)

    def process_ie_result(self, info, download=True):
        make_opus(self.out, seconds=1.0)
        return {"requested_downloads": [{"filepath": self.out}]}  # like yt-dlp: no codec fields here


def run_fetch(meta):
    import json

    import yt_dlp

    FakeYDL.meta = meta
    real, yt_dlp.YoutubeDL = yt_dlp.YoutubeDL, FakeYDL
    FakeYDL.validate_outtmpl = staticmethod(real.validate_outtmpl)  # yt-dlp's option parser uses it
    events._out = io.StringIO()
    try:
        with tempfile.TemporaryDirectory() as d:
            try:
                fetch.fetch("https://youtu.be/x", d)
                error = None
            except fetch.FetchError as e:
                error = str(e)
            lines = [json.loads(l) for l in events._out.getvalue().splitlines()]
            return lines, sorted(os.listdir(d)), error
    finally:
        yt_dlp.YoutubeDL = real


def test_fetch_flow():
    lines, files, error = run_fetch({"title": "Test tone", "acodec": "opus", "abr": 128.7, "live_status": "not_live"})
    assert error is None, error
    done = [l for l in lines if l["event"] == "done"][0]
    assert done["title"] == "Test tone" and done["codec"] == "opus" and done["bitrate"] == 128.7, done
    assert abs(done["duration"] - 1.0) < 0.05, done
    assert files == ["source.wav"], files  # the compressed download is gone


def test_live_stream_downloads_nothing():
    lines, files, error = run_fetch({"title": "Live", "live_status": "is_live"})
    assert error and "live" in error.lower(), error
    assert files == [] and not any(l["event"] == "done" for l in lines), (files, lines)



def test_live_stream_refused_before_format_choice():
    # A stream that's live now often offers only combined video+audio, so format choice fails first;
    # the user must still hear "still going", not "update the downloader".
    import yt_dlp
    info = {"id": "live1", "title": "Live", "extractor": "youtube", "extractor_key": "Youtube",
            "webpage_url": "https://www.youtube.com/watch?v=live1", "live_status": "is_live", "is_live": True,
            "formats": [{"format_id": "95", "url": "https://example.invalid/live.m3u8", "protocol": "m3u8_native",
                         "ext": "mp4", "vcodec": "avc1.4d401f", "acodec": "mp4a.40.2"}]}
    with yt_dlp.YoutubeDL(fetch.ydl_options("/tmp/x", ("node", "/n"))) as ydl:
        try:
            ydl.process_ie_result(dict(info), download=False)
            raise AssertionError("a live stream was accepted")
        except Exception as e:
            assert isinstance(e, fetch.FetchError) and "still going" in str(e), (type(e).__name__, str(e)[:120])


def test_engine_deno_comes_first():
    # A downloaded Unweave has no Node: the engine's own Deno (from PyPI) must be tried first.
    assert fetch.default_runtimes()[0] == os.path.join(sys.prefix, "bin", "deno")


def test_missing_runtime_points_to_set_up_engine():
    # A downloaded Unweave gets its JavaScript runtime from setup; the fix is to run setup again, not to install Node.
    real = fetch.js_runtime
    fetch.js_runtime = lambda candidates=None: None
    try:
        fetch.fetch("https://www.youtube.com/watch?v=x", tempfile.mkdtemp())
        raise AssertionError("expected a FetchError")
    except fetch.FetchError as e:
        assert "Set Up Engine" in str(e), str(e)
    finally:
        fetch.js_runtime = real

if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok  ", name)
