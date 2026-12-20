# Unweave

Unweave splits a song into its parts (vocals, drums, bass, guitar, piano and more) on your own Mac, and
gives you a practice player to learn it. Nothing is uploaded, there is no account, and there is no limit
on how many songs you split.

## What it does

- **Split songs into parts:** vocals, drums, bass, guitar, piano, winds and the rest; lead and backing
  vocals; male and female voices; the pieces of a drum kit.
- **Practice player:** change speed without changing pitch, change key, loop a section, count-in and
  click, chords, lyrics, markers and sections, and mute, solo or turn down any part.
- **Clean up a part:** remove reverb, noise, crowd sound, or other instruments bleeding into it.
- **Export:** parts as WAV, AIFF, FLAC, Apple Lossless, M4A or MP3, a mix of the parts you choose, chord charts with diagrams for guitar, bass, ukulele or piano, a full song report (lyrics with the chords over them, chord diagrams, and the scales that suit the key), and MIDI.
- **Setlists** to keep songs in order for a rehearsal or a gig.
- **Add from a link:** paste a YouTube link to get its audio, kept whole or split into parts.
- **Guitar and bass section:** scales and chord shapes on the neck, chord progressions, naming a chord
  from its notes, note-finding drills, technique exercises, a metronome and printable neck maps.

## What you need

- A Mac with Apple silicon (M1 or later). Intel Macs aren't supported.
- macOS 14 (Sonoma) or later.
- About 4 GB of free space, and an internet connection the first time you open it.

## Install

1. Download **[Unweave-for-Mac.zip](../../releases/latest/download/Unweave-for-Mac.zip)**, the latest version.
   On the [Releases page](../../releases/latest) it's the file of that name under **Assets**; the two
   "Source code" files there are the code, with no app inside.
2. Double-click the zip to unzip it, and drag **Unweave** into your **Applications** folder.
3. Open Unweave. macOS will say it can't check the app for malicious software, because Unweave isn't
   signed with a paid Apple developer account. Click **Done**, then:
   - open **System Settings › Privacy & Security**;
   - scroll down to the message about Unweave and click **Open Anyway**;
   - confirm with your password or Touch ID.

   You only do this once.
4. The first time it opens, Unweave sets itself up: it downloads what it needs to separate songs on your
   Mac (about 500 MB). This takes 5–20 minutes, depending on your internet. If it stops, choose **Retry**:
   what was already downloaded is kept. You can run it again any time from **Unweave › Set Up Engine…**.

The AI models download the first time you use each kind of split or clean-up, and then stay on your Mac.

## Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`) and [uv](https://docs.astral.sh/uv/).

```bash
scripts/setup_engine.sh   # Python and the engine's packages, into ~/Library/Application Support/Unweave
scripts/build_app.sh      # builds build/Unweave.app
scripts/test.sh           # runs the checks
scripts/release.sh        # builds the zip that goes on the Releases page
```

## Licence and credits

Unweave is free for any non-commercial use under the [PolyForm Noncommercial License 1.0.0](LICENSE):
you may use, change and share it, but not sell it. Several of the AI models it uses only allow
non-commercial use too.

Unweave is built on the work of others: Meta's Demucs, the Ultimate Vocal Remover community's models,
CPJKU's beat_this, OpenAI's Whisper, Spotify's basic-pitch, yt-dlp, uv, and many open-source Python
packages. [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists them with their licences.

Only use it on music you have the right to use.
