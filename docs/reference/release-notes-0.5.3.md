# OpenA8DJ 0.5.3 for macOS

- The macOS HAL accepts both whole-frame USB packet sizes at 44.1 and 88.2 kHz in the capture-paced profile, with counters for both sizes and rejected packets.
- Audio callbacks no longer share the USB lifecycle lock. The control bridge recovers its orphaned socket after a host restart. The driver bounds capture retries, confirms transfers have retired before releasing them, and can retry a close that times out.
- Capture copies PCM in contiguous spans. Playback packing resets on the USB queue when playback resumes from silence.

## Validation

On macOS 26.6.2 with an Audio 8 DJ, the driver enumerated with eight inputs and
eight outputs. A short duplex run at 48 kHz delivered 492 callbacks. The control
bridge responded and Traktor streamed through the driver. The operator reported
better response in Traktor, including under computer load. Physical validation
of the fractional-rate correction and measured DVS latency remain pending.

## Installation

Verify the published SHA-256 checksum before opening the installer. The HAL
and tools are signed ad hoc, and the DMG and installer are unsigned. Apple
notarization is pending. See the [installation guide](https://github.com/fersantxez/OpenA8DJ/blob/v0.5.3/docs/user/install.md).
The notarized [0.5.1 download](https://github.com/fersantxez/OpenA8DJ/releases/tag/v0.5.1) remains available.
