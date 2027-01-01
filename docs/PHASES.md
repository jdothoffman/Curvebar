# Curvebar: phase plan and progress

A native macOS menu-bar equalizer. It captures system audio with a Core Audio process tap, applies a
curve stored for the current output device, and plays the result to that device. Built first for the
Kanto Ora over USB-C.

`[x]` done and checked · `[~]` built, not checked on the real thing · `[ ]` not started

| Phase | What | Status |
|---|---|---|
| 0 | Project scaffold | Done |
| 1 | Output devices, follow the default | Done, except a physical plug/unplug |
| 2 | System tap and EQ engine | Done |
| 3 | Per-device profiles and presets | Done |
| 4 | Menu bar, editor, spectrum | Done, needs hands-on use |
| 5 | Ora over USB: validate and tune | **Next. Needs the USB-C cable** |
| 6 | App Store release | Project ready, account steps open |
| 7 | Ora over Bluetooth | Waits for 5 |
| 8 | Custom C DSP | Only if a trigger below is hit |

Last updated 2026-12-19. The audio engine's live checks ran on macOS 27.0.1 with the Ora on **Bluetooth**.

## Working on it

Put your team ID in `Signing.local.xcconfig` (see `App/Signing.xcconfig`), open `Curvebar.xcodeproj` and run.
`project.yml` generates the project, so change settings there and run `xcodegen`.

```bash
cd Core && swift test                     # no audio hardware needed
cd Core && swift test --sanitize=thread   # after touching anything the audio thread shares
```

CI runs both, plus an unsigned app build, on every pull request. All three have to pass before a merge.

Launch argument `-profileFolder DevTest` keeps real profiles out of the way. In Debug builds,
`-startProcessing YES` switches the EQ on at launch.

| Where | What |
|---|---|
| `App/` | SwiftUI: menu-bar panel, editor window, curve and spectrum, Now Playing |
| `Core/Sources/AudioCore/` | Devices, tap and aggregate device, EQ, profiles, controller |
| `Core/Sources/RenderCore/` | The audio callback. C only: no allocation, locks or Swift |

## Phase 0: scaffold
- [x] Xcode project with a Swift package for the core
- [x] Tests that run without audio hardware

## Phase 1: devices
- [x] List outputs; follow default-device and sample-rate changes
- [x] Choosing a device in the app makes it the system default, so the app and macOS never disagree
- [x] Tell the Ora's USB and Bluetooth connections apart
- [~] Plugging and unplugging a device while running

## Phase 2: engine
- [x] Global tap that excludes this app, joined with the output in a private aggregate device
- [x] `AVAudioUnitEQ` (12 bands plus 2 for loudness), then Apple's peak limiter
- [x] Gain of ±12 dB, balance, loudness
- [x] Survives device switches. Live: 4,958 callbacks, 0 missed, then restarted on the new device
- [x] Quitting or crashing gives the original sound back
- [x] Losing the recording permission while running gives the original sound back within about 5 seconds
- [~] Rebuild after sleep, and after the audio service restarts

Decisions worth keeping:
- **The original stays audible until the tap delivers real sound.** A tap without permission returns
  silence, so muting first could leave the Mac mute. If the tap later stays silent for 5 seconds while another
  app is playing, the engine starts over the same way.
- **The first start waits for a click.** Starting the engine is what brings up macOS's question, so the controller
  holds it until Continue is pressed. That also covers the Ora over USB, whose EQ starts switched on.
- **Only one copy processes at a time.** Two copies, such as a TestFlight and an App Store one, would mute each other and
  leave the Mac silent. A lock file decides, and the second copy says so and waits. Version 1.0.0 doesn't know the lock.
- **EQ off means no tap at all**, so there is no added latency or CPU.
- **No band of the audio unit is ever bypassed.** The unit glides to new values by itself, but bypassing one band makes
  them all click, at about -10 dB in an offline test. Unused and switched-off bands are peaks or shelves at 0 dB instead,
  which leave the sound exactly as it was. Changing presets now stays below -54 dB. Costs under 0.2% of one core.
- **Comparing keeps the engine running** and switches every band off that way, so it is instant and does not click.
- **The Mac can still idle sleep.** An open audio stream normally prevents that.
- **The callback was C from the start.** `AVAudioUnitEQ` still does the filtering.

## Phase 3: profiles
- [x] One profile per Core Audio device UID, saved as JSON
- [x] A USB device moved to another port keeps its profile. Its UID contains the port, so the model is
      matched as well
- [x] Built-in and user presets
- [x] Ten music presets: Hip-Hop, R&B, Electronic, Pop, Rock, Hard Rock, Metal, Jazz, Classical, Acoustic.
      Each lowers its gain to make room for its boosts
- [ ] Adjust the music presets by ear on the Ora
- [x] Ora over USB starts with its own curve switched on. Everything else starts flat and off

## Phase 4: interface
- [x] Menu-bar panel and editor window
- [~] Small panel (output, volume, EQ, preset) under a speaker icon that shows the volume. Minimizing
      the editor puts it away in the menu bar, not the Dock
- [x] Mac volume and mute for the current device, in step with the volume keys. Separate from Gain, which
      feeds the EQ. Devices with no Mac volume (most displays) say to use their own control
- [x] Live spectrum with a trail behind its peaks, stopped when its window is hidden. CPU about 6% with the
      editor open, 0.5% closed. Measured before the trail was added
- [x] Drawn curve within 0.5 dB of what `AVAudioUnitEQ` outputs, for every filter type, at 44.1, 48 and 96 kHz
- [x] Now Playing: Apple Music controls in the editor's sidebar, shown with the music note button (⌥⌘P).
      Uses Apple events, limited by the sandbox to Music's playback and library-read groups
- [~] Launch at login: a switch in the app menu, off by default. macOS leaves the editor closed at login
- [~] Shuffle and search in Now Playing. Search covers the user's own library; the rest of Apple Music opens in
      Music, because searching it here would need network access
- [x] The first time EQ is switched on, the panel and editor explain the recording permission before macOS asks.
      `-profileFolder` with a new name shows it again
- [x] A/B button (⌘B): click to switch between the curve and the original sound, hold to switch only while pressed.
      Not saved, and any edit switches back to the curve
- [x] The original plays as loud as the curve: within 0.1 dB on K-weighted pink noise for every built-in preset
- [x] No click when changing presets, or when switching a band on or off, adding or deleting one
- [~] Dragging, typing, presets and VoiceOver, by hand

## Phase 5: Ora over USB
- [ ] Check whether the Ora offers a Mac volume over USB. It does over Bluetooth
- [ ] Confirm the app recognizes it. The USB name is a guess: it looks for "Ora" or "Kanto"
- [ ] 44.1, 48 and 96 kHz (set in Audio MIDI Setup)
- [ ] Unplug while playing, replug, and try another port
- [ ] An hour of playback with 0 missed slices. The count is logged when the engine stops
- [ ] Tune the preset by ear or with a measurement mic. Today it is a cautious guess from the published
      70 Hz–22 kHz range: high pass at 55 Hz, +2.5 dB shelf at 130 Hz, −1.5 dB at 220 Hz
- [ ] With a sub: confirm the toggle and its note match what you hear. The speaker filters itself at
      100 Hz, so the app switches its own high pass off

## Phase 6: App Store
Project setup is done: sandbox, privacy manifest, icon, archive scheme. Account steps
are open. The app needs macOS 27, the only version it has been tested on.
- [x] Privacy policy and support links in the app: the editor's sidebar, the panel and the Help menu

## Phase 7: Ora over Bluetooth
Already has its own profile, flat and off.
- [ ] Tune it separately
- [ ] Check video sync, since the tap adds to Bluetooth's own delay

## Phase 8: custom C DSP
`AVAudioUnitEQ` covers everything so far. Replace it inside `RenderSlice` in `Renderer.m` if one of
these comes up: headphone-style correction (FIR), or a limiter that needs tuning. More bands is not one of
them: `AVAudioUnitEQ` ran 32 in a test, and 12 is this app's own limit.
The curve tests can then hold the new filters to the same response.
