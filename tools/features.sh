#!/bin/zsh
# Run every orukeet feature once against an installed tree and keep the outputs.
# Usage: tools/features.sh ROOT OUT IT.wav CLIPS_DIR PODCAST.wav LONG.wav NUMBERS.wav REALTIME.wav
#   ROOT        install root (bin/orukeet), e.g. ~/Models/orukeet-current
#   IT.wav      short Italian clip; CLIPS_DIR a folder of WAVs for batch and bench
#   REALTIME.wav mono PCM16 WAV streamed to the realtime WebSocket at 1x speed
#   PODCAST.wav multi-speaker clip; LONG.wav a few minutes of speech
#   NUMBERS.wav speech with spoken numbers, in $ITN_LANG (en, es, fr or de; default en)
emulate -L zsh
set -u
ROOT=${1:A}; OUT=${2:A}; IT=${3:A}; CLIPS=${4:A}; POD=${5:A}; LONG=${6:A}; EN=${7:A}; RT=${8:A}
O=$ROOT/bin/orukeet
mkdir -p $OUT
run() {  # run NAME CMD...: log to OUT/NAME.log, report status and wall time
  local name=$1; shift
  local t0=$EPOCHREALTIME
  "$@" > $OUT/$name.log 2>&1
  local rc=$?
  printf '%-22s rc=%d %6.2fs  %s\n' $name $rc $(( EPOCHREALTIME - t0 )) "${*:t}" | cut -c1-160
}
zmodload zsh/datetime
run doctor           $O doctor
run text             $O transcribe $IT -o $OUT/it.txt --force
run words-json       $O transcribe $IT -f json -o $OUT/it.json --force
run srt              $O transcribe $IT -f srt -o $OUT/it.srt --force
run vtt              $O transcribe $IT -f vtt -o $OUT/it.vtt --force
run no-punctuation   $O transcribe $IT --no-punctuation -o $OUT/it-nopunct.txt --force
run batch-dir        $O transcribe $CLIPS -f json --output-dir $OUT/batch -c 4 --force
run diarize-text     $O diarize $POD -o $OUT/pod-diar.txt --force
run diarize-rttm     $O diarize $POD --format rttm -o $OUT/pod.rttm --force
run diarize-words    $O transcribe $POD --diarize -f json -o $OUT/pod-speakers.json --force
run diarize-srt      $O transcribe $POD --diarize -f srt -o $OUT/pod-speakers.srt --force
run vad-masking      $O transcribe $POD --vad -f json -o $OUT/pod-vad.json --force
run stream           $O stream $LONG -f json -o $OUT/long-stream.json --force
run stream-vad-eou   $O stream $LONG --vad-model $ROOT/models/silero-v6.2.0.gguf --vad-based-eou -f json -o $OUT/long-stream-vad.json --force
run offline-long     $O transcribe $LONG -f json -o $OUT/long-offline.json --force
ITN_LANG=${ITN_LANG:-en}
run itn-off          $O transcribe $EN -l $ITN_LANG -o $OUT/numbers-plain.txt --force
run itn-on           $O transcribe $EN -l $ITN_LANG --itn -o $OUT/numbers-itn.txt --force
run bench            $O bench $CLIPS -c 1,4 -n 2

# Live microphone: six seconds, then Ctrl-C (prints what the default input heard).
( $O live > $OUT/live.log 2>&1 & pid=$!; sleep 6; kill -INT $pid; wait $pid; echo "rc=$?" >> $OUT/live.log )
printf '%-22s %s\n' live "$(tail -3 $OUT/live.log | tr '\n' ' ' | cut -c1-120)"

# Server: OpenAI-compatible REST, diarized words, and the realtime WebSocket streaming a file.
PORT=18080
$O serve --port $PORT > $OUT/serve.log 2>&1 &
spid=$!
$ROOT/bin/nemo-speech health --url http://127.0.0.1:$PORT/ready --wait 120 > $OUT/health.log 2>&1
printf '%-22s rc=%d\n' serve-health $?
curl -s http://127.0.0.1:$PORT/v1/models > $OUT/serve-models.json
curl -s -X POST http://127.0.0.1:$PORT/v1/audio/transcriptions -F file=@$IT \
  -F response_format=verbose_json -F 'timestamp_granularities[]=word' > $OUT/serve-transcription.json
printf '%-22s %s\n' serve-rest "$(head -c 120 $OUT/serve-transcription.json)"
curl -s -X POST http://127.0.0.1:$PORT/v1/audio/transcriptions -F file=@$POD \
  -F response_format=verbose_json -F diarization=true > $OUT/serve-diarized.json
printf '%-22s %s\n' serve-diarized "$(head -c 120 $OUT/serve-diarized.json)"
python3 -I ${0:A:h}/realtime_client.py ws://127.0.0.1:$PORT/v1/audio/transcriptions/realtime $RT > $OUT/serve-realtime.json 2> $OUT/serve-realtime.log
printf '%-22s rc=%d %s\n' serve-realtime $? "$(tail -1 $OUT/serve-realtime.log)"
kill $spid; wait $spid 2>/dev/null
