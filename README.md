# Curvebar

[![CI](https://github.com/jdothoffman/Curvebar/actions/workflows/ci.yml/badge.svg)](https://github.com/jdothoffman/Curvebar/actions/workflows/ci.yml)

A native macOS menu-bar equalizer that gives every speaker its own sound. It processes everything your Mac
plays and remembers a separate curve for each output. No driver or kernel extension.

Built first for the Kanto Ora desktop speakers, and works with any output except aggregate devices.

> Early version, for macOS 27 or later. See [docs/PHASES.md](docs/PHASES.md) for what's done and what isn't.

## Features
- Parametric EQ with up to 12 bands you drag on a curve, over a live spectrum
- A separate profile per output device that loads when you switch
- Music presets from Hip-Hop to Classical, plus your own
- Volume, gain with a limiter, loudness and balance
- An A/B button that plays the original sound at the same loudness, so you can judge the EQ fairly
- Optional launch at login, in the Curvebar menu while the editor is open
- Optional Now Playing controls for Apple Music in the editor, with shuffle and a search of your library

## How it works
A Core Audio process tap captures other apps' sound and mutes the original. A C callback runs it through
Apple's `AVAudioUnitEQ` and peak limiter, then plays it to the current output. With EQ off there is no tap at
all, and if the app quits, normal sound comes back.

Now Playing is off until you show it. macOS then asks you to let Curvebar control Music. The equalizer doesn't
need that permission.

Audio is processed in memory. It is never saved or sent anywhere.

## Build
Needs macOS 27 or later and Xcode 27.

1. Create `Signing.local.xcconfig` containing `DEVELOPMENT_TEAM = YOURTEAMID`
2. Open `Curvebar.xcodeproj` and run
3. Switch on EQ, press Continue, and allow System Audio Recording when macOS asks

`project.yml` generates the Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen). Tests need
no audio hardware: `cd Core && swift test`.

## License
Free to build and use. The audio engine in `Core/` is open source under the [MIT License](Core/LICENSE). The
interface, design, icon and name are copyrighted and may not be redistributed. See [LICENSE](LICENSE).

---
Not affiliated with or endorsed by Kanto Audio or Apple.
