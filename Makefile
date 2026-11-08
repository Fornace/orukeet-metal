STORE    ?= orukeet-$(shell date +%Y%m%d)
STAGE    ?= $(HOME)/works/artifacts/fornace-audio-releases/$(STORE)
ASR      ?= $(HOME)/Models/orukeet-current/models/orukeet-v0.1.0-q8.gguf
DIAR     ?= $(HOME)/Models/orukeet-current/models/Nemotron-3-Diarization.q8_0.gguf
VAD      ?= build/models/silero-v6.2.0.gguf
ITN      ?= build/itn/itn_configs
LICENSES ?= licenses

# NeMo-Speech.cpp v0.3.0 + patches, installed with the orukeet front end into build/dist.
all:
	tools/build.sh

# ITN grammars from the NeMo-Speech.cpp v0.3.0 release (unmodified).
$(ITN):
	mkdir -p build/itn
	curl -fsSL -o build/itn/itn_configs.tar.bz2 https://github.com/NVIDIA/NeMo-Speech.cpp/releases/download/v0.3.0/itn_configs.tar.bz2
	tar -xjf build/itn/itn_configs.tar.bz2 -C build/itn

# Silero VAD v6.2.0 as GGUF, through NeMo-Speech.cpp's converter (needs uv; torch is CPU-only here).
$(VAD):
	uv venv -q -p 3.12 build/venv-conv
	uv pip install -q -p build/venv-conv/bin/python "silero-vad==6.2.0" torch "numpy<2.3" "gguf>=0.10.0"
	mkdir -p $(dir $(abspath $(VAD)))
	cd build/src/nemo && $(abspath build/venv-conv/bin/python) convert_model.py silero --outfile $(abspath $(VAD))

# Release tree with models, grammars, licences and release.json (BLAKE3 per file for the installer).
stage: $(ITN) $(VAD)
	python3 -I tools/stage.py $(STAGE) --store $(STORE) --commit $$(git rev-parse HEAD) --itn $(ITN) \
	  --model $(ASR) --model $(DIAR) --model $(VAD) --info docs/release-info.json \
	  $(foreach f,$(wildcard $(LICENSES)/*),--license $(notdir $(f))=$(f))

publish:
	tools/publish.sh $(STAGE)

.PHONY: all stage publish
