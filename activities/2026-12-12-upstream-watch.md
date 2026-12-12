# 2026-12-12 upstream watch

Mac transcript timestamps use links in the existing selectable text view.
The waveform owns playback controls, so jumping while the mix loads changes
the pending position without starting another render or cancelling playback.

Shortcut labels read the active layout only for character keys. The event
tap still matches the saved physical code, so switching layouts never
moves the shortcut. Space and function keys keep their familiar names.
