import Foundation
import Testing

@testable import AudioCore

@MainActor
struct StateTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "CurvebarTests-\(UUID())")
    let speakers = OutputDevice(uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", transport: .builtIn)
    let usb = OutputDevice(uid: "AppleUSBAudioEngine:Kanto:ORA:1000000:1", name: "ORA by Kanto", modelUID: "ORA:1:2", transport: .usb)
    let bluetooth = OutputDevice(uid: "AA-BB:output", name: "ORA by Kanto", modelUID: "ffff", transport: .bluetooth)

    @Test func recognizesTheOraOnly() {
        #expect(usb.isOra && bluetooth.isOra && !speakers.isOra)
        #expect(!OutputDevice(uid: "x", name: "Aurora Coral", transport: .usb).isOra)
        #expect(!OutputDevice(uid: "x", name: "ORA by Kanto", transport: .virtual).isOra)
    }

    @Test func onlyTheUSBOraStartsProcessed() {
        let store = ProfileStore(directory: directory)
        #expect(store.profile(for: usb).isEnabled)
        #expect(store.profile(for: usb).presetName == Preset.ora.name)
        for device in [speakers, bluetooth] {
            #expect(!store.profile(for: device).isEnabled)
            #expect(store.profile(for: device).bands.isEmpty)
        }
    }

    @Test func profilesSurviveRelaunchAndStaySeparate() {
        let store = ProfileStore(directory: directory)
        var profile = store.profile(for: bluetooth)
        profile.gain = 3
        store.setProfile(profile, for: bluetooth)
        store.savePreset(Preset(name: "Mine", bands: [EQBand(.peak, 500, gain: 2)], gain: 1))
        store.saveNow()

        let reloaded = ProfileStore(directory: directory)
        #expect(reloaded.profile(for: bluetooth) == profile)
        #expect(reloaded.profile(for: usb).gain == Preset.ora.gain)
        #expect(reloaded.presets.map(\.name) == ["Mine"])
    }

    @Test func movingTheUSBCableKeepsTheProfile() {
        let store = ProfileStore(directory: directory)
        var profile = store.profile(for: usb)
        profile.balance = 0.25
        store.setProfile(profile, for: usb)
        let moved = OutputDevice(uid: "AppleUSBAudioEngine:Kanto:ORA:2000000:1", name: usb.name, modelUID: usb.modelUID, transport: .usb)
        #expect(store.profile(for: moved).balance == 0.25)
        #expect(store.profile(for: bluetooth).balance == 0)
    }

    @Test func unreadableFileIsKept() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appending(path: "profiles.json"))
        let store = ProfileStore(directory: directory)
        store.setProfile(store.profile(for: speakers), for: speakers)
        store.saveNow()
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.contains { $0.hasPrefix("profiles-unreadable") } && names.contains("profiles.json"))
    }

    @Test func explanationIsRememberedAndOlderFilesStillLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = #"{"presets": [{"name": "Mine", "bands": [], "gain": 1}], "profiles": {}}"#
        try Data(old.utf8).write(to: directory.appending(path: "profiles.json"))
        let store = ProfileStore(directory: directory)
        #expect(store.presets.map(\.name) == ["Mine"])
        #expect(!store.hasExplainedCapture)
        store.setCaptureExplained()
        store.saveNow()
        #expect(ProfileStore(directory: directory).hasExplainedCapture)
    }

    @Test func subwooferTurnsOffOnlyTheHighPass() {
        var profile = ProfileStore(directory: directory).profile(for: usb)
        profile.hasSubwoofer = true
        #expect(profile.settings.bands.filter { !$0.isOn }.map(\.kind) == [.highPass])
        #expect(profile.bands.allSatisfy { $0.isOn })
    }

    @Test(arguments: [40.0, 100, 1_000, 10_000])
    func spectrumReadsFullScaleSineAsZero(frequency: Double) {
        let analyzer = SpectrumAnalyzer()
        let levels = analyzer.measure(sine(frequency, amplitude: 1, count: 4096), sampleRate: 48_000)
        let top = levels.indices.max { levels[$0] < levels[$1] }!
        #expect(abs(levels[top]) < 2)
        #expect(abs(log2(analyzer.frequencies[top] / frequency)) < 0.2)
    }

    @Test func spectrumPeakHangsThenSinksToTheLevel() {
        let analyzer = SpectrumAnalyzer(points: 2)
        let silence = [Float](repeating: SpectrumAnalyzer.floor, count: 2)
        _ = analyzer.advance(to: [-10, SpectrumAnalyzer.floor])
        #expect(analyzer.peaks == [-10, SpectrumAnalyzer.floor])

        var level: Float = 0
        for _ in 0..<10 { level = analyzer.advance(to: silence)[0] }
        #expect(analyzer.peaks[0] == -10 && level < -20)

        for _ in 0..<90 {
            let before = analyzer.peaks[0]
            level = analyzer.advance(to: silence)[0]
            #expect(analyzer.peaks[0] <= before && analyzer.peaks[0] >= level)
        }
        #expect(analyzer.peaks == silence)

        _ = analyzer.advance(to: [-30, SpectrumAnalyzer.floor])
        #expect(analyzer.peaks[0] == -30)
    }
}

extension StateTests {
    @Test func editedPresetNoLongerMatches() {
        var profile = DeviceProfile(matchKey: "")
        profile.apply(.ora)
        for i in profile.bands.indices { profile.bands[i].id = UUID() }  // as after a relaunch
        #expect(profile.matches(.ora))
        profile.bands[0].frequency += 1
        #expect(!profile.matches(.ora))
    }

    /// Uses whatever output this Mac has, but never turns processing on, so nothing audible changes.
    @Test func controllerSavesEdits() throws {
        let controller = AudioController(directory: directory)
        guard let device = controller.current, controller.profile?.isEnabled == false else { return }
        controller.profile?.balance = 0.5
        #expect(controller.status == .off)
        controller.savePreset(named: "Test")
        #expect(controller.profile?.presetName == "Test")
        NotificationCenter.default.post(name: .init("NSApplicationWillTerminateNotification"), object: nil)
        #expect(ProfileStore(directory: directory).profile(for: device).balance == 0.5)
    }
}

extension StateTests {
    /// Switches EQ on but never continues, so no tap is made and macOS is never asked for permission.
    @Test func firstSwitchOnWaitsForTheExplanation() {
        let controller = AudioController(directory: directory)
        guard controller.current?.canProcess == true, controller.profile?.isEnabled == false else { return }
        controller.profile?.isEnabled = true
        #expect(controller.status == .needsExplanation)
        controller.retry()
        #expect(controller.status == .needsExplanation && controller.renderer == nil)
        controller.profile?.isEnabled = false
        #expect(controller.status == .off)
    }
}

extension StateTests {
    @Test func editingEndsTheComparison() {
        let controller = AudioController(directory: directory)
        guard controller.profile?.isEnabled == false else { return }
        controller.isBypassed = true
        #expect(controller.isBypassed)
        controller.profile?.gain = -3
        #expect(!controller.isBypassed)
        controller.isBypassed = true
        controller.profile?.presetName = nil  // not something you can hear
        #expect(controller.isBypassed)
        controller.profile?.isEnabled = true
        #expect(!controller.isBypassed)
        controller.profile?.isEnabled = false
    }
}

extension StateTests {
    /// Writes back the value already set, so nothing audible changes.
    @Test func volumeMatchesTheMac() throws {
        let controller = AudioController(directory: directory)
        guard let device = controller.current, let volume = controller.volume else { return }
        #expect((0...1).contains(volume))
        controller.setVolume(volume)
        #expect(abs(try #require(VolumeControl(uid: device.uid).level) - volume) < 0.02)
    }
}
