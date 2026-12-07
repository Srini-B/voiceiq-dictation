#!/usr/bin/env python3
"""Transcribes make_set.py's raw and denoised clips the way the app does.

realtime  AssemblyAI-STT-3.7-Realtime, 50 ms PCM chunks at real-time pace,
          ForceEndpoint at the end (key-up). English: language_codes ["en"],
          max_accuracy, min_turn_silence 1000; Tamil and Tamil-English:
          Detect (no language), as `RealtimeTranscription` sends them.
batch     pre-recorded STT-3.7 with Universal-2 as fallback, language "en" or
          detected, as `transcribeRecording` sends them.

Writes DATA/denoise/results/<mode>.json: per take the transcript, the model,
the billed seconds and, for realtime, the tail from the last chunk to the
final turn; for batch, the time from upload to completed transcript.
Resumes where it stopped. Needs ASSEMBLYAI_API_KEY.
Usage: transcribe.py realtime|batch [--workers N] [--streams-per-minute N]
"""
import argparse
import asyncio
import json
import os
import subprocess
import time
import urllib.parse
import urllib.request

import websockets

from make_set import OUT

API = "https://api.assemblyai.com"
CHUNK = 1600  # 50 ms at 16 kHz, s16le


def pcm(path) -> bytes:
    return subprocess.run(["ffmpeg", "-loglevel", "error", "-i", str(path), "-f", "s16le", "-ac", "1", "-ar", "16000", "-"],
                          capture_output=True, check=True).stdout


async def realtime(path, lang: str) -> dict:
    params = {"sample_rate": 16000, "speech_model": "assemblyai-stt-3-7-realtime", "inactivity_timeout": 30}
    if lang == "en":
        params.update(mode="max_accuracy", min_turn_silence=1000, language_codes=json.dumps(["en"]))
    url = "wss://streaming.assemblyai.com/v3/ws?" + urllib.parse.urlencode(params)
    audio = pcm(path)
    turns: dict[int, str] = {}
    ended: dict = {}
    state = {"open": False}
    forced = asyncio.Event()
    async with websockets.connect(url, additional_headers={"Authorization": os.environ["ASSEMBLYAI_API_KEY"]}) as ws:
        async def receive():
            async for raw in ws:
                msg = json.loads(raw)
                if msg["type"] == "Turn":
                    state["open"] = not msg.get("end_of_turn")
                    if msg.get("end_of_turn"):
                        turns[msg["turn_order"]] = msg["transcript"]
                        if "sent" in state and "final" not in state:
                            state["final"] = time.monotonic()
                            forced.set()
                elif msg["type"] == "Termination":
                    ended.update(msg)
                    return
                elif msg["type"] == "Error" or "error" in msg:
                    raise RuntimeError(msg)

        receiver = asyncio.create_task(receive())
        start = time.monotonic()
        for i in range(0, len(audio), CHUNK):
            await ws.send(audio[i:i + CHUNK])
            await asyncio.sleep(max(0.0, start + (i + CHUNK) / 32000 - time.monotonic()))
        state["sent"] = time.monotonic()
        if state["open"]:
            await ws.send(json.dumps({"type": "ForceEndpoint"}))
            try:
                await asyncio.wait_for(forced.wait(), 3)
            except asyncio.TimeoutError:
                pass
        else:
            state["final"] = state["sent"]
        await ws.send(json.dumps({"type": "Terminate"}))
        await asyncio.wait_for(receiver, 10)
    return {"text": " ".join(turns[k] for k in sorted(turns) if turns[k].strip()),
            "model": "assemblyai-stt-3-7-realtime",
            "tail": round(state["final"] - state["sent"], 3) if "final" in state else None,
            "billed_seconds": ended.get("session_duration_seconds")}


def _call(url: str, body: bytes | None = None, content_type: str = "application/json") -> dict:
    req = urllib.request.Request(url, data=body, headers={"Authorization": os.environ["ASSEMBLYAI_API_KEY"],
                                                          "Content-Type": content_type})
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read())


def batch_sync(path, lang: str) -> dict:
    started = time.monotonic()
    flac = path.read_bytes()
    upload = _call(f"{API}/v2/upload", flac, "application/octet-stream")["upload_url"]
    body = {"audio_url": upload, "speech_models": ["assemblyai-stt-3-7", "universal-2"]}
    if lang == "en":
        body["language_code"] = "en"
    else:
        body["language_detection"] = True
    tid = _call(f"{API}/v2/transcript", json.dumps(body).encode())["id"]
    while True:
        time.sleep(0.5)
        t = _call(f"{API}/v2/transcript/{tid}")
        if t["status"] == "completed":
            break
        if t["status"] == "error":
            raise RuntimeError(t.get("error"))
    return {"text": t.get("text") or "", "model": t.get("speech_model_used") or t.get("speech_model"),
            "language": t.get("language_code"), "turnaround": round(time.monotonic() - started, 2),
            "billed_seconds": t.get("audio_duration")}


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["realtime", "batch"])
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--streams-per-minute", type=int, default=5)
    args = ap.parse_args()
    spec = json.loads((OUT / "set.json").read_text())
    takes = [(c, cond, variant) for c in spec["clips"] for cond in spec["conditions"] for variant in ("raw", "rnn")]
    out = OUT / "results" / f"{args.mode}.json"
    out.parent.mkdir(exist_ok=True)
    done = json.loads(out.read_text()) if out.exists() else {}
    gate = asyncio.Semaphore(args.workers)
    opened: list[float] = []

    async def one(clip, cond, variant):
        key = f"{clip['id']}__{cond}__{variant}"
        path = OUT / variant / f"{clip['id']}__{cond}.flac"
        async with gate:
            if args.mode == "realtime":
                while len([t for t in opened if time.monotonic() - t < 60]) >= args.streams_per_minute:
                    await asyncio.sleep(1)
                opened.append(time.monotonic())
            for attempt in range(3):
                try:
                    result = (await realtime(path, clip["lang"]) if args.mode == "realtime"
                              else await asyncio.to_thread(batch_sync, path, clip["lang"]))
                    break
                except Exception as e:  # noqa: BLE001
                    print(f"{key}: attempt {attempt + 1} failed: {e!r}", flush=True)
                    await asyncio.sleep(5)
            else:
                return
            done[key] = result
            out.write_text(json.dumps(done, indent=1, ensure_ascii=False))
            print(f"{key:<60} {result['text'][:70]}", flush=True)

    await asyncio.gather(*(one(*t) for t in takes if f"{t[0]['id']}__{t[1]}__{t[2]}" not in done))
    billed = sum(r.get("billed_seconds") or 0 for r in done.values())
    print(f"{out}: {len(done)}/{len(takes)} takes, {billed:.0f} s billed")


if __name__ == "__main__":
    asyncio.run(main())
