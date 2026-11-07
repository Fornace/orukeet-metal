"""Stream a WAV to the realtime transcription WebSocket at 1x speed and print the finals as JSON.

usage: python3 -I tools/realtime_client.py ws://127.0.0.1:8080/v1/audio/transcriptions/realtime IN.wav [--fast]
Needs the `websockets` package. Partials and timing go to stderr.
"""
import asyncio, json, sys, time, wave

import websockets

async def main(url, path, fast):
    w = wave.open(path)
    assert w.getsampwidth() == 2 and w.getnchannels() == 1, 'mono PCM16 WAV'
    rate, pcm = w.getframerate(), w.readframes(w.getnframes())
    chunk = rate * 2 // 10  # 100 ms of PCM16
    finals, partials, first_partial = [], 0, None
    async with websockets.connect(url, max_size=None) as ws:
        print(json.loads(await ws.recv())['type'], file=sys.stderr)
        await ws.send(json.dumps({'type': 'session.update', 'session': {
            'sample_rate': rate, 'word_timestamps': True}}))
        t0 = time.monotonic()

        async def send():
            for i in range(0, len(pcm), chunk):
                await ws.send(pcm[i:i + chunk])
                if not fast:
                    await asyncio.sleep(max(0.0, t0 + (i + chunk) / (2 * rate) - time.monotonic()))
            await ws.send(json.dumps({'type': 'input_audio_buffer.commit'}))

        sender = asyncio.create_task(send())
        while True:
            try:  # once the audio is sent, stop 5 s after the last event
                ev = json.loads(await asyncio.wait_for(ws.recv(), timeout=5 if sender.done() else 30))
            except asyncio.TimeoutError:
                break
            kind = ev.get('type', '')
            if kind.endswith('.delta'):
                partials += 1
                first_partial = first_partial or time.monotonic() - t0
            elif kind.endswith('.completed'):
                finals.append({'t': round(time.monotonic() - t0, 2), 'text': ev.get('transcript', ''),
                               'words': len(ev.get('words') or [])})
            elif kind == 'error':
                print('error', ev, file=sys.stderr)
                break
        await sender
    print(json.dumps(finals, ensure_ascii=False, indent=1))
    audio = len(pcm) / (2 * rate)
    print(f'{len(finals)} finals, {partials} partials, first partial at {first_partial or 0:.2f}s, '
          f'{sum(len(f["text"].split()) for f in finals)} words for {audio:.1f}s of audio', file=sys.stderr)

if __name__ == '__main__':
    asyncio.run(main(sys.argv[1], sys.argv[2], '--fast' in sys.argv[3:]))
