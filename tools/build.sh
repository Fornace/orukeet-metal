#!/bin/zsh
# Build NeMo-Speech.cpp v0.3.0 with the Orukeet Metal patches and the TDT streaming runner,
# the way upstream builds its macOS Metal release (metal-server preset, static SentencePiece
# and ITN dependencies), and install it with the orukeet front end into build/dist.
# Usage: tools/build.sh [JOBS]
set -euo pipefail
HERE=${0:A:h:h}
JOBS=${1:-$(sysctl -n hw.ncpu)}
LOCK=$HERE/sources.lock.json
SRC=$HERE/build/src/nemo
DEPS=$HERE/build/deps
DIST=$HERE/build/dist
BASH4=$(brew --prefix)/bin/bash
for tool in git cmake ninja $BASH4 autoconf automake; do
  command -v $tool >/dev/null || { echo "missing $tool (brew install bash cmake ninja autoconf automake)" >&2; exit 2; }
done
lock() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval("d"+sys.argv[2]))' $LOCK "$1"; }
NEMO_COMMIT=$(lock '["nemo"]["commit"]')

# 1. Pinned sources, patched once (the stamp is a copy of the applied patches).
STAMP=$SRC/.orukeet-patches
if [[ ! -d $SRC/.git ]]; then
  git init -q $SRC
  git -C $SRC fetch -q --depth 1 $(lock '["nemo"]["repository"]') $NEMO_COMMIT
  git -C $SRC checkout -q FETCH_HEAD
  git -C $SRC submodule update --init --depth 1 llama.cpp third_party/cpp-httplib
fi
[[ $(git -C $SRC rev-parse HEAD) == $NEMO_COMMIT ]] || { echo "$SRC is not at $NEMO_COMMIT" >&2; exit 1; }
for sub in llama.cpp third_party/cpp-httplib; do
  [[ $(git -C $SRC/$sub rev-parse HEAD) == $(lock "[\"submodules\"][\"$sub\"]") ]] || { echo "$SRC/$sub is not at the pinned commit" >&2; exit 1; }
done
if [[ ! -f $STAMP ]]; then
  for p in $(lock '["patches"]["nemo"]' | tr -d "[]',"); do git -C $SRC apply $HERE/$p; done
  for p in $(lock '["patches"]["llama.cpp"]' | tr -d "[]',"); do git -C $SRC/llama.cpp apply $HERE/$p; done
  cat $HERE/patches/*/*.patch > $STAMP
elif ! cat $HERE/patches/*/*.patch | cmp -s - $STAMP; then
  echo "patches changed since $SRC was prepared: rm -rf build/src and rerun" >&2; exit 1
fi

# 2. Static dependencies through the pinned upstream scripts (skipped once installed).
[[ -f $DEPS/sentencepiece/lib/libsentencepiece.a ]] ||
  PREFIX=$DEPS/sentencepiece JOBS=$JOBS $BASH4 $SRC/scripts/build_sentencepiece_static.sh $HERE/build/work/sentencepiece
[[ -f $DEPS/itn/lib/libsparrowhawk.a ]] ||
  PREFIX=$DEPS/itn STATIC=1 JOBS=$JOBS $BASH4 $SRC/scripts/build_itn_deps.sh $HERE/build/work/itn

# 3. Configure and build like upstream's macOS Metal release, then install.
(cd $SRC && $BASH4 scripts/configure.sh metal-server \
  -DGGML_NATIVE=OFF -DNEMO_SPEECH_BUILD_GRPC=OFF -DNEMO_SPEECH_WITH_GRPC=OFF \
  -DNEMO_SPEECH_WITH_NORM=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=13.3 \
  -DNEMO_SPEECH_DEPENDENCY_PREFIX=$DEPS)
cmake --build $SRC/build/metal-server --parallel $JOBS
rm -rf $DIST
cmake --install $SRC/build/metal-server --prefix $DIST
install -m 755 $HERE/bin/orukeet $DIST/bin/orukeet
echo "built $DIST ($(git -C $SRC describe --tags 2>/dev/null || echo $NEMO_COMMIT) + $(ls $HERE/patches/*/*.patch | wc -l | tr -d ' ') patches)"
