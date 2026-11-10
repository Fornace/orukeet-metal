# orukeet-metal

**Orukeet speech recognition on Apple Silicon: NeMo-Speech.cpp 0.3.0 on Metal, with Orukeet's Metal kernels and
streaming for its TDT model.** One install gives transcripts with word times (text, JSON, SRT, VTT), speaker
diarization on its own or on words, Silero VAD, streaming and live microphone transcription, a local HTTP server with
an OpenAI-compatible API and a realtime WebSocket, and batch runs over folders. Orukeet (Oruk AI's fine-tune of NVIDIA
Parakeet TDT 0.6B v3, 25 European languages, punctuated output) is the default model.

- **203x realtime on short clips on an M5 Max:** 40 Italian dialogue clips (243 s) in 1.19 s, as fast as Orukeet's own
  Metal runtime and 1.27x faster than NVIDIA's NeMo-Speech.cpp 0.2.0 and 0.3.0 releases on the same model.
- **Same output as Orukeet's runtime:** identical transcripts and word times on all 40 clips; 3.9% WER against the
  reference text.
- **Streaming and live for Orukeet:** upstream NeMo-Speech.cpp refuses to stream TDT models. This build re-decodes
  with the full-context encoder twice a second and commits words once two decodes agree, so `--stream`, `--live`,
  the realtime WebSocket and the C ABI streaming calls all work.
- **Everything NeMo-Speech.cpp ships for macOS:** Nemotron-3 diarization (8 speakers), Silero VAD, ITN for English,
  Spanish, French and German, translation and TTS commands, `bench`, `doctor`.

## Install

On a Fornace Mac, through the model registry (binaries, libraries, models and grammars, BLAKE3-verified):

```bash
cd ~/works/repos/fornace-models && ./install.sh orukeet
~/Models/orukeet-current/bin/orukeet transcribe clip.wav
```

From source (macOS, Xcode command line tools, Homebrew `bash cmake ninja autoconf automake`):

```bash
make            # pinned NeMo-Speech.cpp v0.3.0 + patches/ -> build/dist
make stage      # adds the models, ITN grammars and licences, writes release.json
```

## Use

`bin/orukeet` runs `bin/nemo-speech` with the Orukeet model and its companions found next to it
(`ORUKEET_MODEL`, `ORUKEET_DIAR_MODEL`, `ORUKEET_VAD_MODEL`, `ORUKEET_ITN_DIR` override them).

| Task | Command |
|---|---|
| Transcript | `orukeet transcribe in.wav` |
| Word times | `orukeet transcribe in.wav -f json -o out.json` (`words`: text, start, end in seconds) |
| Subtitles | `orukeet transcribe in.wav -f srt` or `-f vtt` |
| Words with speakers | `orukeet transcribe in.wav --diarize -f json` (each word has `speaker`; SRT/VTT lines get `Speaker N:`) |
| Speakers only | `orukeet diarize in.wav [--format text\|json\|rttm]` |
| VAD | `orukeet transcribe in.wav --vad` (Silero finds silence, which is zeroed before the encoder; also with `stream` and `live`) |
| VAD endpointing | `orukeet stream in.wav --vad-model ~/Models/orukeet-current/models/silero-v6.2.0.gguf --vad-based-eou` |
| Inverse text normalization | `orukeet transcribe in.wav --itn -l en` (`en`, `es`, `fr`, `de`) |
| Raw text | `--no-punctuation` (lowercase, no punctuation) |
| Folder | `orukeet transcribe DIR -f json --output-dir OUT -c 4 [-r]` |
| Streamed file | `orukeet stream in.wav [-f json]` (160 ms chunks, finals at pauses) |
| Microphone | `orukeet live [--diarize]` until Ctrl-C |
| Server | `orukeet serve [--port 8080]`: `POST /v1/audio/transcriptions` (OpenAI form fields, `verbose_json` for words, `diarization=true`), `POST /v1/audio/diarizations`, WebSocket `/v1/audio/transcriptions/realtime` (PCM16 in, partials and finals out), playground at `/` |
| Throughput | `orukeet bench DIR -c 1,2,4` |
| Every option | `orukeet help transcribe` (and `diarize`, `serve`, `bench`) |

Input is WAV at any rate from 8 to 96 kHz (resampled to 16 kHz). Convert anything else first:
`ffmpeg -i in.mp4 -ac 1 -ar 16000 in.wav`. The first run on a Mac compiles the Metal kernels once (about 14 s).

From C, link `lib/libnemo_speech_asr_c.1.dylib` with `include/nemo_speech/asr.h`; `tools/asr_bench.c` is a complete
example (word times, timing).

## Measured (M5 Max)

Speed, 40 Italian dev clips, 242.7 s, one model load, median of 10 runs per clip, three interleaved rounds
(`tools/asr_bench.c`, C ABI, same 16 kHz samples for every runtime):

| Runtime | Total | Realtime | Median clip |
|---|---|---|---|
| This build | 1.194 s | 203x | 28.0 ms |
| Orukeet's runtime (NeMo-Speech.cpp a5b6953 + Orukeet's Metal patches) | 1.194 s | 203x | 28.0 ms |
| NeMo-Speech.cpp 0.3.0 release | 1.513 s | 160x | 34.9 ms |
| NeMo-Speech.cpp 0.2.0 release | 1.509 s | 161x | 34.7 ms |

Transcripts and word times are byte-identical across all four on the 40 clips. WER against the reference text in
`cases.json`: 3.88% (28 of 721 words), 19 clips exact.

Diarization: 146 Il Post podcast clips (36.5 min) in 7.0 s at `-c 4`; 34 clips with two speakers, 2 with three;
segments identical to NVIDIA's 0.3.0 release with the same model on all 146.

Streaming, 3 minutes of an Il Post episode: word error rate between this build's streaming and its offline decode is
8.6%; Orukeet's own pip CLI and the offline decode differ from each other by 12.9%. Realtime WebSocket at 1x speed on
60 s: first partial after 1.4 s, 107 words against 108 offline. Live microphone, an Il Post excerpt played into the
room: same words as the offline decode of that excerpt.

VAD masking is for silence and noise between speech: on the 40 anime mixes (speech over music and effects) plain
decoding scores 4.99% WER on the reference spans and `--vad` 6.38%, so leave it off for dialogue over music.

## How it is built

`tools/build.sh` fetches NeMo-Speech.cpp v0.3.0 and its llama.cpp pin (`sources.lock.json`), applies `patches/`,
builds SentencePiece and the ITN stack statically with upstream's scripts and configures the `metal-server` preset
with ITN, as NVIDIA builds its macOS release:

1. `nemo/0001-metal-relative-position-cache.patch`: Orukeet's attention views and cached positional projections,
   unchanged.
2. `llama.cpp/0001-metal-asr-kernels-and-fusions.patch`: Orukeet's ggml Metal kernels and fusions (flat copy and
   im2col, depthwise im2col+matmul fusion, LSTM gate fusion, one-SIMD-group Q8 GEMV) ported to the ggml inside
   llama.cpp, with their `test-backend-ops` cases (all pass against the CPU backend).
3. `nemo/0002-offline-transducer-streaming.patch`: `RedecodeStreamRunner`, streaming for TDT models: re-decode every
   0.48 s over a window of up to 20 s plus 8 s of left context, commit words two decodes agree on, finals at
   pauses (`--asr.streaming.redecode_interval`, `redecode_max_utterance`, `redecode_left_context`). The same patch
   brings Silero VAD masking and VAD endpointing to TDT models, offline and streamed.

Measurements, design history and rejected streaming designs: `HANDOFF.md`.

## Files

| Path | What |
|---|---|
| `bin/orukeet` | front end over `nemo-speech` with Orukeet defaults |
| `patches/` | the three patches above |
| `tools/build.sh`, `sources.lock.json` | pinned build |
| `tools/stage.py`, `tools/publish.sh` | release tree, `release.json`, R2 upload |
| `tools/asr_bench.c`, `tools/prep16k.py`, `tools/parity.py`, `tools/wer_matrix.py` | speed and parity against other runtimes |
| `tools/features.sh`, `tools/realtime_client.py` | runs every feature against an install |
| `licenses/` | model and grammar licences shipped with the release |

## The family

- [Fornace/melband-metal](https://github.com/Fornace/melband-metal): Kim vocal separation, vocals or dialogue from a mix.
- [Fornace/reuse-metal](https://github.com/Fornace/reuse-metal): RE-USE-laughter speech restoration.
- [Fornace/ears-metal](https://github.com/Fornace/ears-metal): Humaneness Ears listening scores and tags.
- Team skill `fornace-speech`: how the pieces chain.

## Licences

Release [`orukeet-20261108`](https://pub-06296f388be24ad49bd4b3555598523b.r2.dev/orukeet-20261108/release.json) on
Cloudflare R2. Orukeet weights CC BY-SA 4.0 (Oruk AI, from NVIDIA Parakeet TDT 0.6B v3, CC BY 4.0); Orukeet code and
patches MIT; NeMo-Speech.cpp Apache-2.0 with its third-party notices (ggml and llama.cpp MIT, SentencePiece,
OpenFST and Sparrowhawk Apache-2.0, protobuf and RE2 BSD); Nemotron-3-Diarization OpenMDW-1.1; Silero VAD MIT; ITN
grammars from NVIDIA's NeMo-Speech.cpp release (notice in `licenses/NOTICE-itn-grammars`).
