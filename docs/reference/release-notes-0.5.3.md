# OpenA8DJ 0.5.3 local test candidate

- The macOS HAL accepts both whole-frame USB packet sizes at 44.1 and 88.2 kHz in the capture-paced profile, with counters for both sizes and rejected packets.
- Audio callbacks no longer share the USB lifecycle lock. The control bridge recovers its orphaned socket after a host restart. The driver bounds capture retries, confirms transfers have retired before releasing them, and can retry a close that times out.
- Capture copies PCM in contiguous spans. Playback packing resets on the USB queue when playback resumes from silence.

The candidate uses the existing 48 and 96 kHz transfer geometry and latency settings. The planned Traktor, vinyl and CDJ comparison is in the [DVS stability audit](../../docs-state/investigations/macos-dvs-stability-audit.md).
