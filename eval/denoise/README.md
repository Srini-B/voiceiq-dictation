# Software noise reduction: raw vs RNNoise

Tests whether denoising the raw microphone audio in software (xiph RNNoise,
the kind of filter the app could run on its 48 kHz buffers instead of
Apple's voice processing) makes AssemblyAI transcribe dictations better.
It needs no Mac: the clips are real recordings with noise mixed in.
Results and the decision are in `activities/2026-12-07-software-denoise.md`.

## Set

20 clips per stratum, 100 in all. Each clip comes in three noise conditions
(clean, four-talker babble at 5 dB SNR, pink noise at 5 dB SNR), raw and
denoised, so there are 600 takes per transcription mode.

| Stratum | Source |
| --- | --- |
| `en_us` | Voice Arena dictations (US English) |
| `en_ta` | Monsoon en-IN, speakers native to Tamil Nadu |
| `en_acc` | EdAcc, a spread of English accents |
| `ta` | IndicVoices Tamil (conversational, some English words) |
| `ta_en` | 20 Tamil-English sentences, Tamil script plus English words, spoken by gpt-4o-mini-tts |

The real clips come from `eval/hard-audio/fetch.py` and `monsoon_more.py`.
Hindi is left out on purpose.

## Commands

```sh
git clone https://github.com/xiph/rnnoise /tmp/rnnoise && (cd /tmp/rnnoise && ./autogen.sh && ./configure && make)
python3 eval/hard-audio/fetch.py va_dictation monsoon indicvoices_ta edacc && python3 eval/hard-audio/monsoon_more.py
cd eval/denoise
RNNOISE_DEMO=/tmp/rnnoise/examples/rnnoise_demo OPENAI_API_KEY=... python3 make_set.py
ASSEMBLYAI_API_KEY=... python3 transcribe.py batch --workers 8
ASSEMBLYAI_API_KEY=... python3 transcribe.py realtime --workers 2 --streams-per-minute 5
python3 score.py batch; python3 score.py realtime
```

Every `transcribe.py` run is a paid API call. One batch pass costs about
$0.42 (2 h at $0.21/h). One realtime pass costs about $0.60 (2 h of session
at $0.30/h) and takes about 2 hours: with this key, AssemblyAI refuses more
than a couple of concurrent streams.

`transcribe.py` sends the same parameters as the app: English with `en`,
`max_accuracy` and a 1 s `min_turn_silence`, and Tamil and Tamil-English with
Detect. English is scored by WER, Tamil and Tamil-English by CER.
