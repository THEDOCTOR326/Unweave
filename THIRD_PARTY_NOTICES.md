# Third-party notices

Unweave is free and for non-commercial use only (see [LICENSE](LICENSE)). It is built on the work below.

## Carried inside the app download

- **uv** by Astral Software Inc., MIT OR Apache-2.0: <https://github.com/astral-sh/uv>. The app carries a
  copy of uv to install its engine on first launch. Its MIT licence text is at the end of this file.
- **diffq** 0.2.4 by Meta Platforms, Inc., CC BY-NC 4.0 (non-commercial):
  <https://github.com/facebookresearch/diffq>, licence <https://creativecommons.org/licenses/by-nc/4.0/>.
  The app carries a copy built unchanged from its published source, so it installs without Apple's
  developer tools.

## Downloaded from their publishers on first launch

Setup installs these with uv from the Python Package Index (and beat_this from GitHub). They are not
part of this repository or the app download.

- audio-separator (MIT), PyTorch and torchaudio (BSD), librosa (ISC), soundfile (BSD), audioread (MIT),
  NumPy and SciPy (BSD), einops (MIT), ONNX Runtime (MIT), MLX and mlx-whisper (MIT), yt-dlp
  (Unlicense), yt-dlp-ejs (Unlicense), Deno (MIT), PyAV (BSD), pretty_midi (MIT), mido (MIT),
  mir_eval (MIT), basic-pitch (Apache-2.0), beat_this (MIT), and their dependencies, which are MIT,
  BSD, Apache-2.0, ISC, PSF or MPL-2.0 (certifi).
- **lameenc** (LGPL-3.0, MP3 export) and **soxr** (LGPL-2.1): installed as separate, replaceable
  libraries from <https://pypi.org/project/lameenc/> and <https://pypi.org/project/soxr/>.
- No ffmpeg is installed or used.

## AI models, downloaded when first used

Models are not part of this repository or the app download. Each is downloaded from where its maker or
the audio-separator project publishes it, the first time a feature needs it.

| Model | Used for | Made by | Licence |
|---|---|---|---|
| htdemucs, htdemucs_6s (Demucs v4) | Quick split | Meta | MIT, <https://github.com/facebookresearch/demucs> |
| vocals_mel_band_roformer | Studio vocals | Kimberley Jensen | MIT, <https://huggingface.co/KimberleyJSN/melbandroformer> |
| BS-Roformer-SW | Studio drums, bass, guitar, piano | unknown | none found |
| UVR_MDXNET_KARA_2 | Quick lead and backing vocals | Ultimate Vocal Remover team | none stated, <https://github.com/TRvlvr/model_repo> |
| mel_band_roformer_karaoke_becruily | Studio lead and backing vocals | becruily | none stated, <https://huggingface.co/becruily> |
| bs_roformer_male_female_by_aufr33 | Male and female voices | aufr33 | none from the author |
| MDX23C-DrumSep-aufr33-jarredou | Drum kit pieces, drum MIDI | aufr33 and jarredou | none from the authors |
| 17_HP-Wind_Inst-UVR | Winds | Ultimate Vocal Remover team | none stated |
| dereverb_mel_band_roformer_anvuew | Remove reverb | anvuew | GPL-3.0, <https://huggingface.co/anvuew/dereverb_mel_band_roformer> |
| denoise_mel_band_roformer_aufr33 | Remove noise | aufr33, published by ZFTurbo | released in an MIT repository, <https://github.com/ZFTurbo/Music-Source-Separation-Training> |
| mel_band_roformer_crowd_aufr33_viperx | Remove crowd | aufr33 and viperx, published by ZFTurbo | released in an MIT repository, as above |
| beat_this "final0" | Beats and tempo | CPJKU, JKU Linz | MIT, <https://github.com/CPJKU/beat_this> |
| whisper-large-v3-turbo (MLX) | Lyrics | OpenAI | MIT, <https://huggingface.co/openai/whisper-large-v3-turbo> |
| basic-pitch (ICASSP 2022) | MIDI | Spotify | Apache-2.0, <https://github.com/spotify/basic-pitch> |

Where a model's maker stated no licence, all rights stay with its maker. Unweave downloads it from its
public source for personal, non-commercial use and never redistributes it.

## uv licence (MIT)

The copy of uv inside the app is used under its MIT licence:

```
MIT License

Copyright (c) 2025 Astral Software Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
