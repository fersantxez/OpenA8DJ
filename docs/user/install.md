# Install OpenA8DJ On macOS

OpenA8DJ is an independent open-source preservation driver for the Native
Instruments Audio 8 DJ. It is not affiliated with, endorsed by, sponsored by,
or certified by Native Instruments.

This guide installs the current macOS package: the OpenA8DJ audio driver, MIDI
support, Control Center, and command-line tools.

## Requirements

```text
Interface: Native Instruments Audio 8 DJ
Mac: Apple Silicon
Operating system: macOS 26 or later
Access: administrator password during installation
```

The 0.5.3 public binary does not run on Intel Macs.

## Download

Download the current stable release from:

```text
https://github.com/fersantxez/OpenA8DJ/releases/tag/v0.5.3
```

For OpenA8DJ 0.5.3, the release assets are:

```text
OpenA8DJ-0.5.3.dmg
OpenA8DJ-0.5.3-checksums.txt
```

The 0.5.3 DMG includes the driver and tools. The HAL and tools are signed
ad hoc, and the DMG and its embedded installer are unsigned. Apple
notarization is pending.

## Verify The Download

Verify the download against the published checksum before installing:

```sh
shasum -a 256 OpenA8DJ-0.5.3.dmg
grep OpenA8DJ-0.5.3.dmg OpenA8DJ-0.5.3-checksums.txt
```

The SHA-256 value printed by `shasum` must match the value in the checksum
file. Do not install if it differs.

## Normal Install

This is the normal install path:

1. Open `OpenA8DJ-0.5.3.dmg`.
2. Double-click `OpenA8DJ-0.5.3.pkg`.
3. Follow the macOS Installer prompts.
4. Restart the audio app if it was already open.
5. Reconnect the Audio 8 DJ if it does not appear immediately.

## If macOS Shows A Security Warning

If macOS blocks the installer after the checksum matches, you can approve
that installer under **System Settings > Privacy & Security > Open Anyway**.
The [0.5.1 release](https://github.com/fersantxez/OpenA8DJ/releases/tag/v0.5.1)
is available if you need the notarized installer.

## If The Installer Fails

If the package opens but macOS Installer reports an install error, verify the
checksum first, then install the package from the mounted DMG path:

```sh
sudo installer -pkg "/Volumes/OpenA8DJ 0.5.3/OpenA8DJ-0.5.3.pkg" -target /
```

## Installed Files

```text
/Library/Audio/Plug-Ins/HAL/OpenA8DJ.driver
/Library/LaunchAgents/org.opena8dj.midid.plist
/usr/local/bin/opena8dj-control
/usr/local/bin/opena8dj-midid
/usr/local/bin/opena8dj-uninstall
/Library/Documentation/OpenA8DJ
/Applications/OpenA8DJ Control Center.app
/Library/Documentation/OpenA8DJ/ControlSurfaces
```

## Verify The Install

After installation, macOS should show `Open Audio 8 DJ` as an audio device with
8 inputs and 8 outputs.

Open Audio MIDI Setup and confirm `Open Audio 8 DJ` appears with 8 inputs and 8
outputs. If it does not appear, reconnect the Audio 8 DJ once, then reopen the
audio app.

Primary validated rates:

```text
44100
48000
```

MIDI endpoints should appear as:

```text
Open Audio 8 DJ MIDI In
Open Audio 8 DJ MIDI Out
```

## Advanced Support Checks

These checks are for support and development from a source checkout. Normal
users do not need them for installation.

```sh
./build/audio-inspect
./build/audio-io-test 2 44100
./build/audio-io-test 2 48000
./build/midi-list
```

Open `/Applications/OpenA8DJ Control Center.app` to confirm that the profile
controls are available. `DVS Vinyl` is the default profile.

## Traktor / Timecode Vinyl

For Traktor Scratch / DVS, select `Open Audio 8 DJ` in Traktor and calibrate the
control vinyl there. OpenA8DJ keeps the vinyl input path active by default. If
you want to confirm or re-apply that state, open `OpenA8DJ Control Center.app`,
choose `DVS Vinyl`, and click `Apply`.

## Uninstall

Run:

```sh
sudo /usr/local/bin/opena8dj-uninstall
```

This unloads the MIDI bridge, removes installed files, and restarts Core Audio.

## More Help

- [Quick start](quick-start.md)
- [Traktor and Timecode Vinyl](traktor-timecode.md)
- [Control Center](control-center.md)
- [Troubleshooting](troubleshooting.md)
- [Uninstall](uninstall.md)
