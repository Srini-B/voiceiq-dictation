#!/usr/bin/env python3
"""Raw vs RNNoise-denoised dictation clips, for software noise reduction.

Speech: real recordings from the hard-audio set (eval/hard-audio/fetch.py),
20 clips per stratum, plus Tamil-English sentences spoken by OpenAI TTS
(gpt-4o-mini-tts, the dictation eval's "native" voice). Never Hindi.
  en_us     Voice Arena dictations, US English
  en_ta     Monsoon en-IN, speakers native to Tamil Nadu
  en_acc    EdAcc, a spread of English accents
  ta        IndicVoices Tamil (conversational, some English words)
  ta_en     Tamil-English code-switching (TTS), Tamil script + English words
Noise, each clip in three conditions:
  clean     as recorded
  babble5   four other real speakers (Voice Arena clips outside the set) at 5 dB SNR
  pink5     pink noise (fan, air conditioning) at 5 dB SNR
Each condition is then denoised with xiph RNNoise (rnnoise_demo, 48 kHz, as
the app would run it on the 48 kHz mic before resampling), timing the CPU.

Writes DATA/denoise/{raw,rnn}/<clip>.flac and DATA/denoise/set.json.
Needs ffmpeg, RNNOISE_DEMO (path to a built examples/rnnoise_demo) and, for
new Tamil-English clips, OPENAI_API_KEY.
"""
import json
import os
import random
import subprocess
import urllib.request
from pathlib import Path

import numpy as np
import soundfile as sf

HERE = Path(__file__).parent
DATA = Path(os.environ.get("HARD_AUDIO_DATA", HERE.parents[1] / ".amp/in/orb-backup/hard"))
OUT = DATA / "denoise"
RATE = 16_000
PER_STRATUM = 20
STRATA = {"en_us": "va_dictation", "en_ta": "monsoon_ta", "en_acc": "edacc", "ta": "indicvoices_ta"}
TA_EN_VOICE = ("sage", "Speak naturally at brisk dictation speed in the language of the text, with a native "
               "Tamil (Chennai) accent, switching languages mid-sentence exactly as written.")
TA_EN = [
    "நாளைக்கு client call இருக்கு, so please slides ready பண்ணுங்க.",
    "இந்த PR-ஐ review பண்ணிட்டு merge பண்ணிடு, CI already green-ஆ இருக்கு.",
    "Karthik கிட்ட சொல்லு, demo மூணு மணிக்கு shift ஆகுது, Zoom link calendar-ல update பண்ணிருக்கேன்.",
    "Report-ஐ Thursday evening-குள்ள அனுப்பிடுங்க.",
    "Meeting-ல budget பத்தி பேசணும், அதனால spreadsheet-ஐ இன்னைக்கே share பண்ணுங்க.",
    "Server மறுபடியும் down ஆயிடுச்சு, logs-ஐ check பண்ணி restart பண்ணுங்க.",
    "நான் office-க்கு late-ஆ வருவேன், traffic ரொம்ப heavy-ஆ இருக்கு.",
    "Customer complaint-க்கு reply பண்ணிட்டியா, இல்லன்னா இப்போவே email அனுப்பு.",
    "அடுத்த week leave எடுக்கறேன், அதனால handover document ready பண்ணிடறேன்.",
    "Lunch-க்கு biryani order பண்ணலாமா, இல்ல canteen-லயே சாப்பிடலாமா?",
    "Design team-கிட்ட new logo-வோட final version கேளுங்க.",
    "Invoice-ல GST number தப்பா இருக்கு, accounts team-கிட்ட சொல்லி correct பண்ண சொல்லு.",
    "Flight ticket book பண்ணிட்டேன், Chennai-ல இருந்து Bangalore Friday morning ஆறு மணிக்கு.",
    "App-ல login button work ஆகல, iPhone-ல மட்டும்தான் இந்த problem வருது.",
    "Interview candidate-க்கு offer letter அனுப்பறதுக்கு முன்னாடி HR approval வாங்கணும்.",
    "Weekend-ல family-யோட Pondicherry trip plan பண்ணிருக்கோம், hotel booking confirm பண்ணணும்.",
    "Database backup daily night பதினொரு மணிக்கு run ஆகணும், cron job-ஐ check பண்ணு.",
    "அம்மாவுக்கு birthday gift வாங்கணும், Amazon-ல ஏதாவது நல்லதா பாரு.",
    "Sprint planning-ல இந்த ticket-ஐ high priority-ஆ mark பண்ணுங்க.",
    "Electricity bill pay பண்ண மறந்துட்டேன், last date நாளைக்குதான்.",
]


def ffmpeg(*args: str, data: bytes | None = None) -> bytes:
    return subprocess.run(["ffmpeg", "-loglevel", "error", "-y", *args], input=data,
                          capture_output=True, check=True).stdout


def load(path: Path) -> np.ndarray:
    pcm = ffmpeg("-i", str(path), "-f", "s16le", "-ac", "1", "-ar", str(RATE), "-")
    return np.frombuffer(pcm, np.int16).astype(np.float32) / 32768


def save(path: Path, audio: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    sf.write(path, np.clip(audio, -1, 1), RATE, format="FLAC")


def tts(text: str, out: Path) -> None:
    voice, instructions = TA_EN_VOICE
    body = json.dumps({"model": "gpt-4o-mini-tts", "voice": voice, "input": text,
                       "instructions": instructions, "response_format": "wav"}).encode()
    req = urllib.request.Request("https://api.openai.com/v1/audio/speech", data=body, headers={
        "Authorization": f"Bearer {os.environ['OPENAI_API_KEY']}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        wav = r.read()
    save(out, np.frombuffer(ffmpeg("-i", "pipe:0", "-f", "s16le", "-ac", "1", "-ar", str(RATE), "-", data=wav),
                            np.int16).astype(np.float32) / 32768)


def pink(length: int) -> np.ndarray:
    pcm = ffmpeg("-f", "lavfi", "-i", f"anoisesrc=color=pink:sample_rate={RATE}:seed=7:duration={length / RATE + 1}",
                 "-f", "s16le", "-")
    return np.frombuffer(pcm, np.int16).astype(np.float32)[:length] / 32768


def mix(speech: np.ndarray, noise: np.ndarray, snr_db: float) -> np.ndarray:
    noise = np.resize(noise, len(speech))
    gain = np.sqrt(np.mean(speech ** 2) / (np.mean(noise ** 2) * 10 ** (snr_db / 10)))
    out = speech + noise * gain
    peak = np.abs(out).max()
    return out * (0.9 / peak) if peak > 0.9 else out


def rnnoise(audio: np.ndarray) -> tuple[np.ndarray, float]:
    """16 kHz → 48 kHz → RNNoise → 16 kHz. Returns the audio and the CPU
    seconds RNNoise alone took (the resampling is not counted: the app
    already resamples 48 kHz to 16 kHz)."""
    pcm16 = (np.clip(audio, -1, 1) * 32767).astype(np.int16).tobytes()
    up = ffmpeg("-f", "s16le", "-ar", str(RATE), "-ac", "1", "-i", "pipe:0", "-af", "aresample=resampler=soxr",
                "-ar", "48000", "-f", "s16le", "-", data=pcm16)
    tmp = OUT / "tmp"
    tmp.mkdir(parents=True, exist_ok=True)
    (tmp / "in.raw").write_bytes(up)
    before = os.times()
    subprocess.run([os.environ["RNNOISE_DEMO"], str(tmp / "in.raw"), str(tmp / "out.raw")], check=True)
    after = os.times()
    cpu = (after.children_user - before.children_user) + (after.children_system - before.children_system)
    down = ffmpeg("-f", "s16le", "-ar", "48000", "-ac", "1", "-i", str(tmp / "out.raw"), "-af", "aresample=resampler=soxr",
                  "-ar", str(RATE), "-f", "s16le", "-")
    return np.frombuffer(down, np.int16).astype(np.float32) / 32768, cpu


def main() -> None:
    rng = random.Random(20261207)
    manifest = [json.loads(line) for line in (DATA / "manifest.jsonl").read_text().splitlines()]
    intended = json.loads((DATA / "intended.json").read_text()) if (DATA / "intended.json").exists() else {}
    clips = []
    used = set()
    for name, stratum in STRATA.items():
        rows = [r for r in manifest if r["stratum"] == stratum]
        rng.shuffle(rows)
        for r in rows[:PER_STRATUM]:
            used.add(r["id"])
            clips.append(dict(id=f"{name}__{r['id']}", stratum=name, src=str(DATA / "clips" / f"{r['id']}.flac"),
                              lang="ta" if name == "ta" else "en",
                              ref=r.get("intended") or intended.get(r["id"]) or r["spoken"]))
    for i, text in enumerate(TA_EN):
        src = OUT / "ta_en_tts" / f"ta_en_{i:02d}.flac"
        if not src.exists():
            tts(text, src)
        clips.append(dict(id=f"ta_en__{i:02d}", stratum="ta_en", src=str(src), lang="ta", ref=text))

    # Babble: four Voice Arena speakers outside the set, overlapped and looped.
    others = [r for r in manifest if r["stratum"] == "va_dictation" and r["id"] not in used]
    rng.shuffle(others)
    length = RATE * 40
    babble = sum(np.resize(load(DATA / "clips" / f"{r['id']}.flac"), length) for r in others[:4])
    noise_pink = pink(length)

    cpu_total = audio_total = 0.0
    for c in clips:
        speech = load(Path(c["src"]))
        c["seconds"] = round(len(speech) / RATE, 2)
        offset = rng.randrange(0, length - 1)
        for cond, audio in (("clean", speech),
                            ("babble5", mix(speech, np.roll(babble, -offset), 5)),
                            ("pink5", mix(speech, np.roll(noise_pink, -offset), 5))):
            key = f"{c['id']}__{cond}"
            raw, rnn = OUT / "raw" / f"{key}.flac", OUT / "rnn" / f"{key}.flac"
            if not raw.exists():
                save(raw, audio)
            if not rnn.exists():
                denoised, cpu = rnnoise(audio)
                save(rnn, denoised)
                cpu_total += cpu
                audio_total += len(audio) / RATE
        print(c["id"], flush=True)
    if audio_total:
        print(f"RNNoise CPU: {cpu_total:.2f} s for {audio_total:.0f} s of audio "
              f"(real-time factor {cpu_total / audio_total:.4f})")
    (OUT / "set.json").write_text(json.dumps({"clips": clips, "conditions": ["clean", "babble5", "pink5"]},
                                             indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
