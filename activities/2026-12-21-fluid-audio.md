# FluidAudio 0.18.8, 2026-12-21

The app and both evaluation packages pin `7e73ea3` (0.18.8). The Mac keeps its GGUF speech models. For iPhone and iPad, the installer and inference code share one decoder choice. The iPhone 12 family, iPad Air 4 and iPad 10 keep their existing v4 download because [FluidAudio found a slowdown on A14](https://github.com/FluidInference/FluidAudio/commit/e05cb63).

I checked the 16 files at `FluidInference/cohere-transcribe-2.0-nano-coreml` revision `e7abe352` against the Hub tree. Nine files matched LFS sizes and SHA-256 digests. For seven Git files I checked the downloaded bytes against the Git blob IDs and computed SHA-256. The INT8 decoder needs the separate cross-attention model. The full download is 454,448,193 bytes, down from 529,766,194. A separate folder keeps the old verification marker available to launch cleanup so it can request a replacement.

Release check for cyron: upgrade a real iPhone with Nano already installed, check the replacement download and dictate on device. An A14 phone should keep its existing download.
