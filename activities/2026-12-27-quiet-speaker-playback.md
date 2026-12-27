# Quiet speakers after the 0.29.0 release gate

The third gate found three edge cases in quiet speech recovery. Assign Speakers used a stricter test than transcription, DC offset masked periodic speech, and an owner leaking into the system track could sound remote. The follow-up shares the per-window selection test with playback, centers only the pitch analysis and compares mixed tracks relative to their own speech levels.

The release review also found a steady 120 Hz fan with less wind could pass as speech. A numerical check recovered 40 of 40 quiet 220 Hz windows after centering at ±750 Int16 bias, versus zero before. The hum check targets sustained 100 and 120 Hz energy only: rejecting every sustained tone would also reject the voice control. Ordinary level selection and saved recordings do not change. New quiet cuts use v11 rather than reusing possibly misaligned v10 words. Reverting restores the old selection and cache lookup without deleting either cache.
