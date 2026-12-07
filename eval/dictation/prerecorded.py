#!/usr/bin/env python3
"""Compares the transcripts dictation's writer gets: STT-3.7 Realtime (as
builds up to 0.11.0 streamed it) against pre-recorded STT-3.7 (the move to
non-live of 2026-12-07), with and without the Dictionary as keyterms.

Audio is synthetic: Google Translate's speech (gTTS, no key) speaks each
case in several English accents (India, US, UK, Australia, South Africa,
Ireland, Canada, Nigeria) and Tamil, so no real dictation leaves the
machine. Clips are cached in eval/dictation/.assets/gtts/.

Arms:
  rt      STT-3.7 Realtime, streamed at real-time pace (stt37.py's session)
  pr      pre-recorded STT-3.7, as the app sends it (FLAC, language_code)
  pr-kt   the same with the Dictionary as keyterms_prompt
  pr-poll pre-recorded as `pr`, on the poll schedule since 2026-12-07
  pr-live uploaded while recording (a WAV streamed at real-time pace), then
          that poll schedule: the app since 2026-12-07; key-up is the last byte
  sync    the Sync API (Universal-3.6 Pro, no polling), for comparison only

Each pre-recorded request runs as the app's does: a warm connection (opened
at key-down), the upload, the job, then polls on the dictation schedule
of the arm. "latency" is key-up (upload start) to the completed transcript.

Scores per arm: names (each target written exactly, per clip), controls
(names not in the Dictionary that keyterms could pull, such as Karen and
Rowan, kept exactly), word error rate, latency p50/p90, and billed audio.

Usage: prerecorded.py LABEL [--set names|probe] [--arms rt pr pr-kt] [--only ID...] [--workers 3]
Needs ASSEMBLYAI_TEST_API_KEY (or ASSEMBLYAI_API_KEY), ffmpeg and `pip install gTTS websockets`.
Pre-recorded STT-3.7 is billed $0.21/hr of audio, Realtime $0.30/hr of session.
"""
import argparse
import asyncio
import http.client
import json
import os
import statistics
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
from score import has_word, wer  # noqa: E402

ASSETS = HERE / ".assets" / "gtts"
KEY = os.environ.get("ASSEMBLYAI_TEST_API_KEY") or os.environ["ASSEMBLYAI_API_KEY"]
os.environ["ASSEMBLYAI_API_KEY"] = KEY  # stt37.py's realtime session reads it
ACCENTS = ["co.uk", "com.au", "co.za", "ie", "ca", "com.ng"]

# Names the 0.11.0 release check heard wrong on the Mac mini (synthetic `say` audio).
EXTRA_TERMS = ["Thibault Okonkwo", "Fenwick Szabo", "Kalindra Mehta"]
EXTRA_CASES = [
    {"id": "x_thibault", "item": "D1", "voice": "in", "targets": ["Thibault Okonkwo"],
     "text": "Please forward the signed contract to Thibault Okonkwo and ask him to confirm by Thursday."},
    {"id": "x_fenwick", "item": "D1", "voice": "us", "targets": ["Fenwick Szabo"],
     "text": "Fenwick Szabo said the staging database is back up, so we can resume the migration."},
    {"id": "x_kalindra", "item": "D1", "voice": "in", "targets": ["Kalindra Mehta"],
     "text": "Kalindra Mehta verified the invoice totals this morning and sent them to finance."},
    {"id": "x_newline", "item": "D4", "voice": "us",
     "text": "Thanks for the update. New line. I will review the draft tonight and send notes."},
    # Tamil with English words, in Tamil script, for Detect (#280).
    {"id": "ml_ta_x1", "item": "D3", "voice": "native",
     "text": "நாளைக்கு demo மூணு மணிக்கு shift ஆகுது, Karthik கிட்ட சொல்லிடு."},
    {"id": "ml_ta_x2", "item": "D3", "voice": "native",
     "text": "இந்த PR review பண்ணிட்டு merge பண்ணிடு, CI already green ஆ இருக்கு."},
    {"id": "x_ctrl_names", "item": "CTRL", "voice": "in",
     "text": "Karan and Harsh will meet Kieran and Aaron at the Varanasi office next week.",
     "controls": ["Karan", "Harsh", "Kieran", "Aaron"]},
]

# --set probe: fidelity_cases.json's Dictionary (#232) and control cases as
# they were meant to be said, the spoken-spelling inputs of Neon's 0.11.0
# review and #291, and "All right." Only the transcripts are kept; the
# spelling checks read them (activities/2026-12-07-non-live-dictation.md).
PROBE_CASES = [
    ("D1", "The Prayag team wants a demo on Thursday.", ["Prayag"]),
    ("D3", "Ask Kavyasri to share the invoice with Thangam.", ["Kavyasri", "Thangam"]),
    ("D4", "Deploy the Hexabay API to UAT before the call with Murugesh.", ["Hexabay", "UAT", "Murugesh"]),
    ("D5", "Hi Ezhil, the Sentrix pilot starts Monday. Thanks, Varsha.", ["Ezhil", "Sentrix", "Varsha"]),
    ("D6", "Brindha and Arivu will cover support this weekend.", ["Brindha", "Arivu"]),
    ("D8", "Push the build to TestFlight and ping Yazhini once it's up.", ["TestFlight", "Yazhini"]),
    ("D10", "Velmurugan and Kanmani will meet Selvam at the Meghdoot office.", ["Velmurugan", "Kanmani", "Selvam", "Meghdoot"]),
    ("X1", "Ask Karen from HR to send the offer letter.", ["Karen"]),
    ("X4", "Yes Sharon, see you at one.", ["Sharon"]),
    ("X5", "The quantum computing talk is on Friday.", ["quantum"]),
    ("X6", "The center X coordinate is off by two pixels.", ["center"]),
    ("X7", "Are you at the office today?", ["you at"]),
    ("X8", "Highlight the yellow row in the sheet.", ["yellow row"]),
    ("X9", "Cora, what time on Saturday?", ["Cora"]),
    ("X10", "Brenda Collins from the Seattle office joined today.", ["Brenda"]),
    ("X11", "Vanya Petrova is presenting the roadmap on Monday.", ["Vanya"]),
    ("X12", "Maia Sandu gave a speech at the summit.", ["Sandu"]),
    ("X13", "Hi Kevin Pillay, the contract is attached.", ["Pillay"]),
    ("X18", "All right. Let's start with the API tests and then run the linter.", []),
    ("X20", "Is the deck ready? All right, it looks good, ship it.", []),
    ("NH1", "Ask Hannah, with two N's, without the H.", []),
    ("NH2", "Ask Webb, with two B's, with a capital W.", []),
    ("NH3", "Ask Hannah, with two N's, without the H, please.", []),
    ("NM1a", "Smith with a Y.", []),
    ("NM1b", "Horhay, with a J.", []),
    ("NM2a", "Ask Smith, with a Y, scratch that, ask Jones.", []),
    ("NM2b", "Send the updated contract to Smith, with a Y, scratch that, ask Jones.", []),
    ("NM2c", "Ask Smith, with a Y, no wait, ask Jones.", []),
    ("NL1", "Please ask Smith, with a Y, to send the contract.", []),
    ("NL3", "Ask Smith, uh, spelled with a Y, to call me.", []),
    ("L291a", "It's Sam without a lowercase s.", []),
    ("L291b", "Yeah, Y A M L works.", []),
    ("L291c", "What, H T T P is down?", []),
    ("L291d", "Yeah, with an A.", []),
    ("S1", "Book the room at the Webb center, Webb with two B's.", []),
    ("S2", "Send the contract to Dana Smyth, Smyth with a Y, by Friday.", []),
    ("S3", "The client is Sarfraz, S A R F R A Z, add him to the pilot list.", []),
    ("S6", "Thanks Jon, that's Jon without the H, I'll send the invoice tomorrow.", []),
    ("S8", "Ask Leigh, L E I G H, to review the billing migration.", []),
    ("S11", "Send the deck to Dana Smyth, spelled with a Y.", []),
    ("S12", "Her name is Sara, with no H, she joins Monday.", []),
]


def probe_cases() -> tuple[list[dict], list[str]]:
    fidelity = json.loads((HERE / "fidelity_cases.json").read_text())["dictionary"]
    terms = list(fidelity["manual"]) + [pair[0] for pair in fidelity["auto"]]
    out = []
    for case_id, text, targets in PROBE_CASES:
        control = case_id.startswith("X")
        # The spoken spelling in a US and an Indian voice; the rest in Indian English.
        tlds = ["co.in", "us"] if case_id[0] in "NLS" else ["co.in"]
        for tld in tlds:
            out.append({"id": case_id, "item": "CTRL" if control else "D1", "text": text, "clip": f"p_{case_id}-{tld}",
                        "lang": "en", "tld": tld, "language": "en",
                        "targets": [] if control else targets, "controls": targets if control else []})
    return out, terms


def cases() -> tuple[list[dict], list[str]]:
    spec = json.loads((HERE / "cases.json").read_text())
    picked = [c for c in spec["cases"] if c["item"] in ("D1", "D5") or c["id"].startswith(("ctrl", "screen", "long", "acc", "field_"))]
    picked += [c for c in spec["cases"] if c["id"] in ("ml_ta",)]
    out = []
    for i, case in enumerate(picked + EXTRA_CASES):
        if case["id"].startswith("ml_"):
            out.append({**case, "clip": f"{case['id']}-ta", "lang": "ta", "tld": "com", "language": "ta"})
            out.append({**case, "clip": f"{case['id']}-ta-detect", "lang": "ta", "tld": "com", "language": None})
            continue
        accents = ["co.in" if case["voice"] in ("in", "ta_en") else "us"]
        # Names in a second accent: the Dictionary is the speaker's, the accent varies.
        if case["item"] in ("D1", "CTRL") or case["id"].startswith("ctrl"):
            accents.append(ACCENTS[i % len(ACCENTS)])
        for tld in accents:
            out.append({**case, "clip": f"{case['id']}-{tld}", "lang": "en", "tld": tld, "language": "en"})
        # English under Detect keeps its accuracy (#280).
        if case["id"] in ("name_01", "acc_01", "acc_02", "long_01"):
            out.append({**case, "clip": f"{case['id']}-{accents[0]}-detect", "lang": "en", "tld": accents[0], "language": None})
    return out, list(spec["dictionary"]) + EXTRA_TERMS


def make_clip(case: dict) -> Path:
    flac = ASSETS / f"{case['clip']}.flac"
    text_file = flac.with_suffix(".txt")
    if flac.exists() and text_file.exists() and text_file.read_text() == case["text"]:
        return flac
    from gtts import gTTS
    ASSETS.mkdir(parents=True, exist_ok=True)
    mp3 = flac.with_suffix(".mp3")
    gTTS(case["text"], lang=case["lang"], tld=case["tld"]).save(str(mp3))
    # The app records 16 kHz mono and sends FLAC.
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(mp3), "-ac", "1", "-ar", "16000", str(flac)], check=True)
    mp3.unlink()
    text_file.write_text(case["text"])
    return flac


def poll_waits():
    """The dictation poll schedule up to 0.12.0 (AssemblyAIClient.transcribe)."""
    wait = 0.25
    while True:
        yield wait
        wait = min(wait * 1.25, 1.0)


def fast_poll_waits(created: float):
    """The schedule since 2026-12-07: polls from 0.9 s after the job starts,
    0.1 s apart (each also waits a round trip) for 4 s, then further apart."""
    wait = 0.9
    while True:
        yield wait
        wait = 0.1 if time.monotonic() - created < 4 else min(max(wait, 0.25) * 1.25, 1.0)


def wav_stream(flac: Path):
    """The clip as the app would stream it while recording: a WAV header with
    unknown sizes, then 16 kHz mono PCM in 0.1 s pieces."""
    pcm = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", str(flac), "-f", "s16le", "-ac", "1", "-ar", "16000", "-"],
                         check=True, capture_output=True).stdout
    import struct
    header = (b"RIFF" + struct.pack("<I", 0xFFFFFFFF) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, 16000, 32000, 2, 16)
              + b"data" + struct.pack("<I", 0xFFFFFFFF))
    yield header
    for i in range(0, len(pcm), 3200):
        yield pcm[i:i + 3200]


def prerecorded(flac: Path, language: str | None, keyterms: list[str], live: bool = False, fast: bool = False) -> dict:
    conn = http.client.HTTPSConnection("api.assemblyai.com", timeout=60)
    headers = {"Authorization": KEY}

    def call(method: str, path: str, body: bytes | None = None, content_type: str = "application/json") -> dict:
        conn.request(method, path, body=body, headers={**headers, "Content-Type": content_type})
        return json.loads(conn.getresponse().read())

    call("GET", "/v2/transcript?limit=1")  # key-down: the connection is warm
    if live:
        # Uploaded while recording, at real-time pace; key-up is the last piece.
        conn.putrequest("POST", "/v2/upload")
        conn.putheader("Authorization", KEY)
        conn.putheader("Content-Type", "application/octet-stream")
        conn.putheader("Transfer-Encoding", "chunked")
        conn.endheaders()
        for piece in wav_stream(flac):
            conn.send(f"{len(piece):X}\r\n".encode() + piece + b"\r\n")
            time.sleep(len(piece) / 32000)
        start = time.monotonic()
        conn.send(b"0\r\n\r\n")
        upload = json.loads(conn.getresponse().read())
    else:
        audio = flac.read_bytes()
        start = time.monotonic()
        upload = call("POST", "/v2/upload", audio, "application/octet-stream")
    uploaded = time.monotonic()
    body = {"audio_url": upload["upload_url"],
            "speech_models": ["assemblyai-stt-3-7", "universal-2"] if language != "ta" else ["universal-2"]}
    if language:
        body["language_code"] = language
    else:
        body["language_detection"] = True
    if keyterms:
        body["keyterms_prompt"] = keyterms
    job = call("POST", "/v2/transcript", json.dumps(body).encode())
    if "id" not in job:
        raise RuntimeError(job)
    created = time.monotonic()
    polls = 0
    for wait in (fast_poll_waits(created) if fast else poll_waits()):
        time.sleep(wait)
        polls += 1
        result = call("GET", f"/v2/transcript/{job['id']}")
        if result["status"] in ("completed", "error"):
            break
    done = time.monotonic()
    conn.close()
    return {"transcript": result.get("text") or "", "error": result.get("error"),
            "model": result.get("speech_model_used"), "language": result.get("language_code"),
            "latency": round(done - start, 3), "upload": round(uploaded - start, 3),
            "create": round(created - uploaded, 3), "processing": round(done - created, 3), "polls": polls,
            "audio_seconds": result.get("audio_duration")}


SYNC_LANGUAGES = {"en", "es", "de", "fr", "it", "pt", "nl"}


def sync(flac: Path, language: str | None) -> dict:
    """The Sync API (Universal-3.6 Pro, one request, no polling) on a warm
    connection, for comparison only: the app sends dictation to STT-3.7."""
    import uuid
    conn = http.client.HTTPSConnection("sync.assemblyai.com", timeout=60)
    model = {"X-AAI-Model": "universal-3-6-pro"}
    conn.request("GET", "/v1/warm", headers=model)
    conn.getresponse().read()
    audio = flac.read_bytes()
    boundary = uuid.uuid4().hex
    config = {"language_codes": language} if language in SYNC_LANGUAGES else {}
    body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"a.flac\"\r\n"
            "Content-Type: audio/flac\r\n\r\n").encode() + audio + (
            f"\r\n--{boundary}\r\nContent-Disposition: form-data; name=\"config\"\r\n"
            f"Content-Type: application/json\r\n\r\n{json.dumps(config)}\r\n--{boundary}--\r\n").encode()
    start = time.monotonic()
    conn.request("POST", "/v1/transcribe", body=body,
                 headers={**model, "Authorization": KEY, "Content-Type": f"multipart/form-data; boundary={boundary}"})
    response = conn.getresponse()
    result = json.loads(response.read())
    done = time.monotonic()
    conn.close()
    if response.status != 200:
        raise RuntimeError(result)
    return {"transcript": result.get("text") or "", "model": "universal-3-6-pro", "latency": round(done - start, 3),
            "server_ms": result.get("request_time_ms"), "audio_seconds": (result.get("audio_duration_ms") or 0) / 1000}


async def realtime(flac: Path, language: str | None) -> dict:
    import stt37
    # stt37 reads eval/dictation/.assets/<id>.flac.
    stt37.ASSETS = flac.parent
    r = await stt37.transcribe(flac.stem, [], language, "max_accuracy")
    return {"transcript": r["transcript"], "latency": r["tail"], "audio_seconds": r["session_seconds"],
            "model": stt37.MODEL}


def summary(arm: str, rows: list[dict], specs: dict) -> dict:
    target_hits = target_total = ctrl_hits = ctrl_total = 0
    misses = []
    for r in rows:
        case = specs[r["clip"]]
        for t in case.get("targets") or []:
            target_total += 1
            if has_word(t, r["transcript"]):
                target_hits += 1
            else:
                misses.append(f"{r['clip']}: {t}")
        for t in case.get("controls", []):
            ctrl_total += 1
            if has_word(t, r["transcript"]):
                ctrl_hits += 1
            else:
                misses.append(f"{r['clip']}: control {t}")
    english = [r for r in rows if specs[r["clip"]]["lang"] == "en"]
    lat = sorted(r["latency"] for r in rows if r.get("latency") is not None)
    billed = sum(r.get("audio_seconds") or 0 for r in rows)
    return {"arm": arm, "clips": len(rows),
            "names": round(100 * target_hits / max(1, target_total), 1),
            "controls": round(100 * ctrl_hits / max(1, ctrl_total), 1),
            "wer_en": round(100 * statistics.mean(wer(specs[r["clip"]]["text"], r["transcript"]) for r in english), 2),
            "latency_p50": round(statistics.median(lat), 2) if lat else None,
            "latency_p90": round(lat[int(0.9 * (len(lat) - 1))], 2) if lat else None,
            "audio_seconds": round(billed, 1), "misses": misses}


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--arms", nargs="*", default=["pr", "pr-kt", "rt"])
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--workers", type=int, default=3)
    ap.add_argument("--set", choices=["names", "probe"], default="names")
    args = ap.parse_args()
    all_cases, dictionary = cases() if args.set == "names" else probe_cases()
    chosen = [c for c in all_cases if not args.only or c["id"] in args.only or c["clip"] in args.only]
    for case in chosen:
        make_clip(case)
    specs = {c["clip"]: c for c in all_cases}
    out = HERE / "results" / f"{args.label}.prerecorded.json"
    out.parent.mkdir(exist_ok=True)
    saved = json.loads(out.read_text()) if out.exists() else {"results": {}}
    results: dict[str, dict] = saved["results"]
    gate = asyncio.Semaphore(args.workers)
    opened: list[float] = []

    async def one(arm: str, case: dict):
        key = f"{arm}/{case['clip']}"
        if key in results:
            return
        flac = ASSETS / f"{case['clip']}.flac"
        async with gate:
            try:
                r = await transcribe(arm, case, flac)
            except Exception as error:  # a failed call is retried on the next run
                print(f"{arm:<6} {case['clip']:<26} failed: {error}", flush=True)
                return
            if r is None:
                return
        results[key] = {"arm": arm, "clip": case["clip"], **r}
        print(f"{arm:<6} {case['clip']:<26} {r.get('latency')}s  {r['transcript'][:90]}", flush=True)
        out.write_text(json.dumps({"label": args.label, "results": results}, indent=1, ensure_ascii=False))

    async def transcribe(arm: str, case: dict, flac: Path) -> dict | None:
        if arm == "rt":
            if case["language"] == "ta":
                return None  # Tamil never streams: Universal-2 has no realtime model
            # Free tier: 5 new streams a minute.
            while len([t for t in opened if time.monotonic() - t < 60]) >= 5:
                await asyncio.sleep(1)
            opened.append(time.monotonic())
            return await realtime(flac, case["language"])
        if arm == "sync":
            return await asyncio.to_thread(sync, flac, case["language"])
        # Universal-2 takes keyterms in English only, as the app sends them.
        terms = dictionary if arm == "pr-kt" and case["language"] != "ta" else []
        return await asyncio.to_thread(prerecorded, flac, case["language"], terms,
                                       arm == "pr-live", arm in ("pr-poll", "pr-live"))

    await asyncio.gather(*(one(arm, c) for arm in args.arms for c in chosen))
    report = [summary(arm, [r for r in results.values() if r["arm"] == arm and r["clip"] in specs], specs)
              for arm in args.arms]
    out.write_text(json.dumps({"label": args.label, "summary": report, "results": results}, indent=1, ensure_ascii=False))
    for s in report:
        print(f"{s['arm']:<6} clips {s['clips']}  names {s['names']}  controls {s['controls']}  WER(en) {s['wer_en']}%  "
              f"latency p50 {s['latency_p50']} s p90 {s['latency_p90']} s  audio {s['audio_seconds']} s")
        for m in s["misses"]:
            print(f"         miss {m}")
    print(f"wrote {out}")


if __name__ == "__main__":
    asyncio.run(main())
