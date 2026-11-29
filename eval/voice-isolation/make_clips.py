#!/usr/bin/env python3
"""Noisy dictation clips with exact references, for Voice isolation on vs off.

Each clip is one sentence spoken by macOS `say`, mixed with one noise at a
fixed speech-to-noise ratio:
  babble  four other sentences in other voices, overlapping, looped
  pink    pink noise (ffmpeg anoisesrc), like a fan or air conditioning
Writes CLIPS/<id>.wav (16 kHz mono) and CLIPS/references.json.
Mac only (`say`, ffmpeg). Usage: make_clips.py CLIPS [SNR_DB ...] (default 5)
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
import soundfile as sf

RATE = 16_000
SENTENCES = [
    "Can you move the design review to Thursday at three and send the deck to Priya before then.",
    "The quarterly numbers look better than expected, but shipping costs went up eleven percent.",
    "Please remind me to call the dentist tomorrow morning and book a cleaning for next month.",
    "I think we should cut the onboarding flow down to two screens and drop the survey entirely.",
    "Order two large pizzas, one margherita and one with mushrooms, and have them here by seven.",
    "The build failed again on the iPhone simulator, so I'm rolling back yesterday's change.",
    "Let's meet at the coffee shop near the station, the one with the green awning, at noon.",
    "Send the contract to legal and ask them to flag anything about termination or renewal.",
    "My flight lands at nine forty in the evening, so I'll check in at the hotel around eleven.",
    "We need three more volunteers for Saturday, mostly to carry boxes and set up the tables.",
    "Turn the thermostat down two degrees and close the blinds in the living room, please.",
    "The new hire starts on Monday, so set up her laptop, email and badge by Friday afternoon.",
]
VOICES = ["Samantha", "Daniel", "Karen", "Moira"]
BABBLE = [
    "Did you see the game last night, it went to overtime twice.",
    "I'm not sure the bus runs this late on a Sunday.",
    "She said the soup was too salty but ate all of it anyway.",
    "We could paint the hallway blue if the landlord agrees.",
]
BABBLE_VOICES = ["Fred", "Tessa", "Rishi", "Fiona"]


def say(text: str, voice: str, tmp: Path) -> np.ndarray:
    out = tmp / f"{abs(hash((text, voice)))}.wav"
    try:
        subprocess.run(["say", "-v", voice, "--data-format=LEI16@16000", "-o", str(out), text], check=True)
    except subprocess.CalledProcessError:
        subprocess.run(["say", "--data-format=LEI16@16000", "-o", str(out), text], check=True)
    audio, rate = sf.read(out, dtype="float32")
    assert rate == RATE
    return audio if audio.ndim == 1 else audio.mean(axis=1)


def looped(audio: np.ndarray, length: int) -> np.ndarray:
    return np.resize(audio, length)


def pink(length: int, tmp: Path) -> np.ndarray:
    out = tmp / "pink.wav"
    seconds = length / RATE + 1
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
                    f"anoisesrc=color=pink:sample_rate={RATE}:duration={seconds}", str(out)], check=True)
    audio, _ = sf.read(out, dtype="float32")
    return audio[:length]


def mix(speech: np.ndarray, noise: np.ndarray, snr_db: float) -> np.ndarray:
    # Half a second of noise alone on each side, as a dictation starts and ends.
    pad = RATE // 2
    speech = np.concatenate([np.zeros(pad, np.float32), speech, np.zeros(pad, np.float32)])
    noise = looped(noise, len(speech))
    p_speech = np.mean(speech[pad:-pad] ** 2)
    p_noise = np.mean(noise ** 2)
    noise = noise * np.sqrt(p_speech / (p_noise * 10 ** (snr_db / 10)))
    out = speech + noise
    return (out * (0.5 / max(1e-9, np.abs(out).max()))).astype(np.float32)


def main() -> None:
    clips = Path(sys.argv[1])
    snrs = [float(s) for s in sys.argv[2:]] or [5.0]
    clips.mkdir(parents=True, exist_ok=True)
    references = {}
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        babble = sum(looped(say(s, v, tmp), RATE * 20) for s, v in zip(BABBLE, BABBLE_VOICES))
        for i, sentence in enumerate(SENTENCES):
            speech = say(sentence, VOICES[i % len(VOICES)], tmp)
            for snr in snrs:
                for name, noise in (("babble", babble), ("pink", pink(len(speech) + RATE, tmp))):
                    clip_id = f"s{i:02d}-{name}-{snr:g}db"
                    sf.write(clips / f"{clip_id}.wav", mix(speech, noise, snr), RATE)
                    references[clip_id] = sentence
    (clips / "references.json").write_text(json.dumps(references, indent=2))
    print(f"wrote {len(references)} clips to {clips}")


if __name__ == "__main__":
    main()
