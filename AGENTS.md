# orukeet-metal

NeMo-Speech.cpp v0.3.0 on Metal with Orukeet as the default ASR model (`orukeet`, `nemo-speech`). Read `README.md`
first; engineering log, measurements and rejected designs: `HANDOFF.md`.

- Build: `make` (`tools/build.sh`: pinned sources from `sources.lock.json`, the three patches in `patches/`, static
  SentencePiece and ITN through upstream's scripts, `metal-server` preset). Release: `make stage`, then `make publish`.
- Parity before a patch change lands: `tools/asr_bench.c` built against the new `lib/` on the 40 dev clips
  (`tools/prep16k.py`), then `tools/parity.py` against Orukeet's own runtime output saved in the measurement receipts
  (`results/dev_oruk.json`): transcripts and word times identical 40/40. Ops: `test-backend-ops -b MTL0` for SHORT_CONV_FUSION,
  LSTM_GATES_FUSION, IM2COL, CPY, MUL_MAT (all pass).
- Features end to end: `tools/features.sh ROOT OUT ...` against an installed tree.
- Benchmarks under `fornace-gpu-lock run`, interleaved with the reference runtimes.
- The Orukeet model is unstable on some truncated windows (drops a span or drifts into English); every runtime does
  the same. Streaming commits only words two consecutive decodes agree on; never emit a single decode as final.

## Homes

| What | Where |
|---|---|
| Code | `~/works/repos/orukeet-metal`, `matchbox::github/Fornace/orukeet-metal` |
| Release (binaries, libraries, models, ITN grammars, licences, release.json) | R2 `fornace-models/orukeet-20261108/`, public `https://pub-06296f388be24ad49bd4b3555598523b.r2.dev/orukeet-20261108/` |
| Local install | `~/Models/orukeet-current` via `~/works/repos/fornace-models/install.sh orukeet` |
| Release staging copy | `~/works/artifacts/fornace-audio-releases/orukeet-20261108` |
| Upstream sources | `~/works/reference/NeMo-Speech.cpp`, `~/works/reference/orukeet` (Oruk-AI, read-only) |
| Orukeet's own runtime (parity reference) | output on the 40 dev clips: `results/dev_oruk.json` in the measurement receipts; runtime not installed (the pip wheel's `orukeet install --device auto --cache DIR` recreates `runtime-metal-998c3376955a`) |
| Measurement receipts (bench JSON, feature run outputs, logs, port scripts) | `~/works/artifacts/orukeet-metal/measurements-20261108` |
| Team skill | `fornace-speech` |
| Family | `~/works/repos/melband-metal`, `~/works/repos/reuse-metal` |
