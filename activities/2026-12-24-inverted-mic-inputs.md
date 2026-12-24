# Inverted microphone inputs, 24 December 2026

Both concerns from #459 reproduced on the Mac mini. With a 0.5 RMS foreground input and two opposite 0.05 RMS background inputs, pausing the foreground sent the background to the recording at 0.04999 RMS. With inverted copies alternating between 99% and 101% relative gain, the recorded sample changed sign on the second buffer (−8,274 instead of a positive sample above 7,800). Both tests failed at `e0e398f4`.

Keep the fallback channel until another contributes over 25% more energy. Limit its gain to twice its power share, at most one. The quiet pair contributes about 2% of recent power during the first 32 ms pause, so its expected output is about 0.00104 RMS. A balanced pair carrying the only speech still gets full gain. This affects dictation only.
