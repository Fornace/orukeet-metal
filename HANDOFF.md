# orukeet-metal handoff

Goal (Francesco, 2026-11-07): one native install that gives Fornace Macs everything NeMo-Speech.cpp can do with
Orukeet (Oruk-AI's Parakeet TDT 0.6B v3 fine-tune, the mandated recognizer): word times, json/srt/vtt, Sortformer
diarization standalone and on words, Silero VAD, streaming and live, punctuation, ITN, local HTTP server, batch.
Published like melband-metal and reuse-metal (R2 + fornace-models).

## Decision: NeMo-Speech.cpp v0.3.0 built with Orukeet's Metal patches

Measured on the 40 Italian dev clips (`~/works/scratch/pipeline-search/cases/dev/*/baseline.wav`, 242.7 s), decoded
to 16 kHz exactly as the orukeet pip package does (PyAV s16 resampler, `tools/prep16k.py`), one C driver over the C
ABI (`tools/asr_bench.c`: model loaded once, each clip warmed once then 10 timed runs, median), M5 Max, three
interleaved rounds:

| Runtime | Sum of medians | Realtime | Median clip | Output vs Orukeet runtime |
|---|---|---|---|---|
| Orukeet runtime (NeMo a5b6953 + ggml c03b4e2 + Orukeet patches) | 1.194 s | 203x | 28.0 ms | reference |
| NeMo-Speech.cpp 0.2.0 release | 1.509 s | 161x | 34.7 ms | identical 40/40 |
| NeMo-Speech.cpp 0.3.0 release | 1.513 s | 160x | 34.9 ms | identical 40/40 |
| This build: 0.3.0 + ported patches | 1.194 s | 203x | 28.0 ms | identical 40/40 (text and word times) |

The upstream releases are 1.27x slower on Orukeet; the gap is the Orukeet patches (encoder 25.4 vs 19.3 ms on a
9.9 s clip: depthwise im2col/copy kernels; decoder loop 22 vs 19.5 ms: LSTM gate fusion, one-SIMD-group Q8 GEMV).
0.3.0 also brings upstream fixes 0.2.0 lacks (diarization speaker attribution and word timing, mmap weight loading,
Q8 pointwise precision, streaming startup). Shipping 0.2.0 would give up both. WER vs `cases.json` reference text:
3.88% (28/721 words), 19/40 exact, same as Orukeet's runtime.

Partial builds (same 40 clips): 0.3.0 source build without patches 1.456 s; + NeMo rel-pos cache patch 1.416-1.431 s;
+ ported ggml patches 1.188 s; with `GGML_METAL_FUSION_DISABLE=1` 1.303 s.

## Patches (`patches/`, applied by `tools/build.sh`)

1. `nemo/0001-metal-relative-position-cache.patch`: Orukeet's, verbatim; applies to v0.3.0 with 1-line offsets.
   `NEMO_SPEECH_METAL_POS_CACHE_DISABLE=1` turns it off at run time.
2. `llama.cpp/0001-metal-asr-kernels-and-fusions.patch`: Orukeet's 0021 + 0022 ported to the ggml inside llama.cpp
   bd4f514 (v0.3.0 replaced the standalone ggml submodule with llama.cpp's; kernels now live in split
   `kernels/*.metal`, `use_fusion` is a method). Same kernels and conditions. Its test-backend-ops cases are included
   (one `test_cpy` call takes the new `ne_dst` argument). On MTL0 vs CPU: SHORT_CONV_FUSION 128/128,
   LSTM_GATES_FUSION 60/60, RELATIVE_SHIFT_VIEW 24/24, ATTENTION_INPUT_VIEWS 24/24, POS_PROJECTION_CACHE 6/6,
   IM2COL 102/102, CPY 198/198, DUP 12/12, CONT 79/79, MUL_MAT 1289/1289.
3. `nemo/0002-offline-transducer-streaming.patch`: `RedecodeStreamRunner`. Upstream throws "this transducer encoder
   is offline-only" for TDT models on every streaming path (CLI `--stream`/`--live`, realtime WebSocket, C ABI
   `streaming_recognize`, which Orukeet's own Python `stream()` calls). The runner re-decodes a window with the offline
   encoder every 0.48 s (`asr.streaming.redecode_interval`), window up to 20 s (`redecode_max_utterance`), plus up to
   8 s of left context (`redecode_left_context`) whose words are discarded.

## Streaming design and what was rejected

The Orukeet model (all three runtimes, checked on the same slices) is unstable on truncated windows: the decode of
0-20.64 s of an Il Post episode returns 21 words where 0-20.16 s returns 31; 0-21.12 s drifts into English; 18.16-49.92
s drops the first 12 words of a sentence. Speech that starts 2-5.5 s into a window, with no lead-in, also drifts into
English ("At the initial anni 80..."), while the same speech after a 6 s jingle stays Italian.

- Rejected v1: close the utterance after 800 ms with no new words and emit that decode as final. Words at the window
  edge are often not emitted yet ("Di lui," was cut), and one collapsed decode became a final (lost sentences).
- Rejected v2: same plus two-decode endpoint confirmation and left context. Fixed the language drift, still lost three
  sentences in 3 min when a forced cut used a collapsed decode.
- Kept v3, local agreement: a word is committed when two consecutive decodes give the same text (punctuation and case
  included) within 4 frames; committed words are never revised; finals carry committed words only (endpoint silence
  after the last committed word, `force_eou`, or a full window, which then moves to the quietest 100 ms after the
  committed words). Re-decoded copies of the last committed words (up to 4, within 1 s) are dropped.

3-minute Il Post excerpt (`bench10.wav` 0-180 s), pairwise WER between Orukeet's own pip CLI (24-30 s windows),
NeMo offline (whole file), and this build's streaming:

| | offline | pip | stream | stream + endpointing |
|---|---|---|---|---|
| offline | 0 | 12.9% | 8.6% | 8.9% |
| pip | 12.9% | 0 | 10.1% | 10.3% |

The two offline decoders disagree more with each other than streaming disagrees with either. File-mode `--stream`
runs at ~8x realtime on the M5 Max (every 0.48 s decodes up to 28 s); live, that is about 12% of the GPU.

## VAD for TDT models

Upstream wires Silero only into the cache-aware RNNT and buffered CTC streaming runners; `OfflineRunner` ignores it, so
`--vad-model --vad-masking` and `--vad-based-eou` did nothing for Orukeet. Patch 0002 adds both: the samples under mel
frames the `VadMasker` rejects are zeroed before decoding (ln(2^-24) = -16.635, the extractor's log guard, is the
masker's fill value, so zeroed audio gives the masked features), in `OfflineRunner` and per re-decode in
`RedecodeStreamRunner`; with `--vad-based-eou` the streaming endpoint reads silence from the VAD timeline.
Measured: on the 40 anime mixes, WER on the reference spans 4.99% plain vs 6.38% with masking (Silero calls some
speech under music silence); streaming 3 min Il Post vs offline: 8.6% plain, 8.5% VAD endpointing, 9.7% masking.

## Feature run (`tools/features.sh`, staged release tree, M5 Max, 2026-11-08)

| Feature | Command | Result |
|---|---|---|
| doctor | `orukeet doctor` | Metal M5 Max; asr, diarization, http, integrated_vad, punctuation, realtime_websocket, text_normalization, translation, tts |
| transcript | `transcribe IT.wav` | 0.19 s wall per 9.9 s clip including load; punctuated Italian |
| word times | `-f json` | words with start/end; identical to Orukeet runtime on 40/40 dev clips |
| subtitles | `-f srt`, `-f vtt` | two-line cues |
| raw text | `--no-punctuation` | lowercase, no punctuation |
| batch | `transcribe DIR -c 4 --output-dir` | 40 JSON in 1.47 s |
| diarize | `diarize --format rttm` over 146 Il Post clips | 7.0 s; 34 two-speaker, 2 three-speaker; identical to NVIDIA 0.3.0 release |
| speaker words | `transcribe --diarize -f json/srt` on the 36 multi-speaker clips | 24 have words from 2+ speakers; SRT lines `Speaker N:` |
| VAD | `--vad` offline and streamed; `--vad-based-eou` | acts (18/40 mixes change); numbers above |
| stream | `stream` 3 min | 21 s; 8.6% WER vs offline, 5 sentence ends mid-sentence (25 before the 0.6 s hold-back) |
| live | `live`, Il Post excerpt played into the room | same words as offline (one comma) |
| ITN | `--itn -l es`, `-l fr` | "dos mil veinticuatro, a las tres y media" -> "2024, a las 3:30"; "quinze heures trente" -> "15 h 30"; en and de already written by the model |
| bench | `bench DIR -c 1,4` | 189x realtime at c=1 (with WAV load), p50 30 ms |
| server REST | `POST /v1/audio/transcriptions` verbose_json, `diarization=true` | words; words with `speaker` |
| server realtime | WebSocket 60 s at 1x | first partial 1.43 s, 116 partials, 4 finals, 107 words (offline 108) |

## Status

See the log below; update it at each milestone.

## Log

- 2026-11-08 v1 release `orukeet-20261108` from b895eed: 79 objects, 864 MB on R2 `fornace-models/orukeet-20261108/`
  (public `https://pub-06296f388be24ad49bd4b3555598523b.r2.dev/orukeet-20261108/release.json`); registered in fornace-models
  0f1478f (`./install.sh orukeet`, 42 s, BLAKE3-verified); the installed copy gives the same 40/40 parity and 203x,
  and diarization identical to NVIDIA's release. r2.dev answers 403 to Python's default `Python-urllib` user agent:
  `tools/publish.sh` sends one.
