"""Download a YouTube video's best audio stream as it is, then decode it to a WAV for the app."""
import glob
import os
import re
import shutil
import sys

import numpy as np
import soundfile as sf

from . import events

# Opus is YouTube's best stereo audio (measured: content to 20 kHz, its AAC stops near 16 kHz).
# Plain "bestaudio" can pick a 5.1 surround track, so the fallback keeps to stereo first.
FORMAT = "bestaudio[acodec=opus]/bestaudio[audio_channels<=2]/bestaudio"

# The app's library copy is a WAV, whose header can't hold more than ~3 h 23 min at 44.1 kHz float stereo.
MAX_SECONDS = 3 * 3600

_RUNTIMES = ["~/.local/node/bin/node", "/opt/homebrew/bin/node", "/usr/local/bin/node", "~/.bun/bin/bun", "~/.deno/bin/deno"]


class FetchError(Exception):
    """A problem to show the user as it is."""

    user_facing = True


def default_runtimes():
    """Where to look for a JavaScript runtime, best first: the engine's own Deno (installed with the
    engine, so a downloaded Unweave needs nothing else), then the usual places, then PATH."""
    found = [os.path.join(sys.prefix, "bin", "deno")]
    found += [os.path.expanduser(p) for p in _RUNTIMES]
    return found + [p for p in (shutil.which(n) for n in ("node", "bun", "deno")) if p]


def js_runtime(candidates=None):
    """(name, path) of a JavaScript runtime yt-dlp can use for YouTube, or None.

    The app's PATH doesn't include ~/.local or Homebrew, so the usual places are checked first."""
    if candidates is None:
        candidates = default_runtimes()
    for path in candidates:
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return os.path.basename(path), path
    return None


def ydl_options(out_dir, runtime):
    """yt-dlp options, built from its own command-line parser so every option has the shape it expects."""
    import yt_dlp

    name, path = runtime
    opts = yt_dlp.parse_options([
        "-f", FORMAT, "--no-playlist", "--js-runtimes", f"{name}:{path}",
        "-o", os.path.join(out_dir, "source.%(ext)s"), "--no-part", "--quiet", "--no-warnings",
        "--abort-on-error",  # the command line's default skips errors, which would hand back no info at all
    ]).ydl_opts
    # Runs before a format is picked: a live stream often has no audio-only format, and that error would mislead.
    opts["match_filter"] = lambda info, incomplete=False: check_playable(info)
    return opts


def check_playable(info):
    status = info.get("live_status")
    if info.get("is_live") or status == "is_live":
        raise FetchError("This live stream is still going. Try again after it ends and YouTube has processed it.")
    if status == "is_upcoming":
        raise FetchError("This live stream or premiere hasn't started yet. Try again once it has finished.")
    if status == "post_live":
        raise FetchError("This live stream just ended and YouTube is still processing it. Try again in a few hours.")
    if (info.get("duration") or 0) > MAX_SECONDS:
        raise FetchError("This video is over 3 hours long. Unweave takes songs up to 3 hours.")


_MESSAGES = [  # (words in yt-dlp's error, message for the user), first match wins
    (("private video",), "This video is private, so it can't be downloaded."),
    (("confirm your age",), "YouTube wants an age check, which needs a sign-in, so Unweave can't download this video."),
    (("not a bot",), "YouTube asked for a sign-in to check this isn't a bot. Wait a while and try again, or update the downloader in Settings."),
    (("members-only", "join this channel"), "This video is for channel members only."),
    (("rate-limited", "try again later"),
     "YouTube is limiting downloads from this Mac for now. Try again in about an hour."),
    (("http error 403", "requested format is not available", "unable to extract", "signature", "nsig", "challenge"),
     "YouTube refused the download. Update the downloader in Settings → Downloads, then try again."),
    (("video unavailable", "video is unavailable", "has been removed", "not available in your country", "blocked it"),
     "This video is unavailable: it may have been removed, or blocked where you are."),
    (("incomplete youtube id", "unsupported url", "is not a valid url"),
     "That doesn't look like a link to a YouTube video. Copy the link from the address bar or the Share button."),
    (("urlopen error", "timed out", "network is unreachable", "connection"),
     "Couldn't reach YouTube. Check the internet connection and try again."),
]


def friendly_error(text):
    low = text.lower()
    for words, message in _MESSAGES:
        if any(w in low for w in words):
            return message
    first = text.strip().splitlines()[0] if text.strip() else "The download failed."
    return re.sub(r"^ERROR:\s*(\[[^\]]+\]\s*[^:]*:\s*)?", "", first).strip() or "The download failed."


def decode_to_wav(src, dest):
    """Decodes any audio file to a float WAV at its own sample rate, in stereo. Returns seconds."""
    import av

    with av.open(src) as container:
        stream = container.streams.audio[0]
        rate = stream.codec_context.sample_rate
        resampler = av.AudioResampler(format="fltp", layout="stereo", rate=rate)
        chunks = []
        for frame in container.decode(stream):
            chunks += [f.to_ndarray() for f in resampler.resample(frame)]
        chunks += [f.to_ndarray() for f in resampler.resample(None)]
    if not chunks:
        raise FetchError("The download has no audio in it.")
    data = np.concatenate(chunks, axis=1).T
    tmp = dest + ".part.wav"
    sf.write(tmp, data, rate, subtype="FLOAT", format="WAV")
    os.replace(tmp, dest)
    return data.shape[0] / rate


def fetch(url, out_dir):
    import yt_dlp

    runtime = js_runtime()
    if runtime is None:
        raise FetchError("YouTube links need a part of the engine that's missing. Choose Unweave › Set Up Engine…, "
                         "then try again.")
    os.makedirs(out_dir, exist_ok=True)

    def hook(d):
        total = d.get("total_bytes") or d.get("total_bytes_estimate")
        if d.get("status") == "downloading" and total:
            events.progress(d.get("downloaded_bytes", 0) / total)

    events.stage("download", "Downloading", 1, 2)
    opts = ydl_options(out_dir, runtime)
    opts["progress_hooks"] = [hook]
    try:
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info(url, download=False)  # the chosen format's codec and bitrate are on this
            check_playable(info)
            ydl.process_ie_result(dict(info), download=True)
    except yt_dlp.utils.DownloadError as e:
        raise FetchError(friendly_error(str(e))) from None

    files = [f for f in glob.glob(os.path.join(out_dir, "source.*")) if not f.endswith(".wav")]
    if not files:
        raise FetchError("The download finished but no audio file arrived. Try again.")
    events.stage("decode", "Reading the audio", 2, 2)
    wav = os.path.join(out_dir, "source.wav")
    seconds = decode_to_wav(files[0], wav)
    for f in files:
        os.remove(f)
    events.emit("done", path=wav, title=info.get("title") or "YouTube audio", duration=round(seconds, 3),
                codec=info.get("acodec"), bitrate=info.get("abr"))
