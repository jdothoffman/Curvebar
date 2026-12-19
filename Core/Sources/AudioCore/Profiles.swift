import Foundation
import OSLog

private let log = Logger(subsystem: "app.curvebar", category: "profiles")

public struct Preset: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var bands: [EQBand]
    public var gain: Double
    public var id: String { name }

    public static let flat = Preset(name: "Flat", bands: [], gain: 0)

    /// A conservative starting point from the Ora's published 70 Hz–22 kHz range, not from measurements.
    /// The high pass keeps energy the drivers can't reproduce from eating headroom, the shelf fills in just
    /// above it, and the dip offsets the low-mid buildup of speakers standing on a desk.
    public static let ora = Preset(
        name: "Ora (USB)",
        bands: [
            EQBand(.highPass, 55),
            EQBand(.lowShelf, 130, gain: 2.5),
            EQBand(.peak, 220, gain: -1.5, bandwidth: 1.2),
        ],
        gain: -2)

    public static let warm = Preset(
        name: "Warm",
        bands: [EQBand(.lowShelf, 180, gain: 2.5), EQBand(.highShelf, 6_000, gain: -2)], gain: -2.5)

    public static let voice = Preset(
        name: "Voice",
        bands: [EQBand(.highPass, 80), EQBand(.peak, 250, gain: -2), EQBand(.peak, 3_000, gain: 3, bandwidth: 1.5)],
        gain: -2)

    public static let general = [flat, ora, warm, voice]

    /// Starting points by genre. Bass is lifted with peaks around 80–110 Hz, not shelves: small speakers
    /// can play that range, and deeper boosts would only use up headroom.
    public static let music = [
        music("Hip-Hop", [  // weight under the beat, clear vocals
            EQBand(.peak, 85, gain: 4.5, bandwidth: 1.4), EQBand(.peak, 300, gain: -2, bandwidth: 1.2),
            EQBand(.peak, 3_500, gain: 1.5, bandwidth: 1.2), EQBand(.highShelf, 10_000, gain: 1.5),
        ]),
        music("R&B", [  // round bass, smooth voice
            EQBand(.peak, 90, gain: 3, bandwidth: 1.4), EQBand(.peak, 350, gain: -1.5),
            EQBand(.peak, 2_500, gain: 1, bandwidth: 1.5), EQBand(.highShelf, 9_000, gain: 1.5),
        ]),
        music("Electronic", [  // kick and sparkle, leaner middle
            EQBand(.peak, 80, gain: 4, bandwidth: 1.3), EQBand(.peak, 400, gain: -2, bandwidth: 1.5),
            EQBand(.highShelf, 8_000, gain: 2.5),
        ]),
        music("Pop", [  // gentle lift at both ends, vocals forward
            EQBand(.peak, 100, gain: 2, bandwidth: 1.3), EQBand(.peak, 350, gain: -1),
            EQBand(.peak, 3_000, gain: 1.5, bandwidth: 1.5), EQBand(.highShelf, 10_000, gain: 1.5),
        ]),
        music("Rock", [  // punchy drums, guitars forward
            EQBand(.peak, 100, gain: 2.5, bandwidth: 1.2), EQBand(.peak, 400, gain: -1.5),
            EQBand(.peak, 2_500, gain: 2, bandwidth: 1.4), EQBand(.highShelf, 9_000, gain: 1.5),
        ]),
        music("Hard Rock", [  // more kick and guitar bite, less boxiness
            EQBand(.peak, 100, gain: 3, bandwidth: 1.2), EQBand(.peak, 450, gain: -2, bandwidth: 1.2),
            EQBand(.peak, 2_200, gain: 2.5, bandwidth: 1.3), EQBand(.highShelf, 8_000, gain: 1),
        ]),
        music("Metal", [  // tight low end, scooped mids, pick attack
            EQBand(.peak, 90, gain: 3.5, bandwidth: 1), EQBand(.peak, 450, gain: -3.5, bandwidth: 1.4),
            EQBand(.peak, 4_000, gain: 3, bandwidth: 1.2), EQBand(.highShelf, 10_000, gain: 1),
        ]),
        music("Jazz", [  // warm upright bass, natural middle, some air
            EQBand(.peak, 110, gain: 1.5, bandwidth: 1.5), EQBand(.peak, 300, gain: -1),
            EQBand(.highShelf, 8_000, gain: 1),
        ]),
        music("Classical", [  // close to flat, softer strings, more hall
            EQBand(.peak, 100, gain: 1, bandwidth: 1.5), EQBand(.peak, 3_000, gain: -1, bandwidth: 1.5),
            EQBand(.highShelf, 10_000, gain: 1.5),
        ]),
        music("Acoustic", [  // less boom, more string and voice detail
            EQBand(.peak, 200, gain: -1.5, bandwidth: 1.2), EQBand(.peak, 2_500, gain: 1.5, bandwidth: 1.4),
            EQBand(.highShelf, 9_000, gain: 2),
        ]),
    ]

    public static let builtIn = general + music

    /// Lowers the gain by the curve's highest boost, so a full-scale track stays out of the limiter.
    private static func music(_ name: String, _ bands: [EQBand]) -> Preset {
        let frequencies = (0...200).map { 20 * pow(1000, Double($0) / 200) }
        let peak = EQSettings(bands: bands).response(at: frequencies, sampleRate: 48_000).max() ?? 0
        return Preset(name: name, bands: bands, gain: -(max(peak, 0) * 2).rounded(.up) / 2)
    }
}

public struct DeviceProfile: Codable, Equatable, Sendable {
    /// Off means no tap at all: the system plays exactly as it would without the app.
    public var isEnabled = false
    public var bands: [EQBand] = []
    public var gain = 0.0
    public var balance = 0.0
    public var loudness = 0.0
    public var presetName: String? = Preset.flat.name
    public var hasSubwoofer = false
    var matchKey: String

    /// With a sub connected, the app's high pass would starve it: the speaker does its own crossover.
    public var settings: EQSettings {
        var bands = bands
        if hasSubwoofer {
            for i in bands.indices where bands[i].kind == .highPass { bands[i].isOn = false }
        }
        return EQSettings(bands: bands, gain: gain, balance: balance, loudness: loudness)
    }

    public mutating func apply(_ preset: Preset) {
        bands = preset.bands
        gain = preset.gain
        presetName = preset.name
    }

    /// Whether the curve is still exactly the preset's. Band identity doesn't matter, only the values.
    public func matches(_ preset: Preset) -> Bool {
        gain == preset.gain && bands.count == preset.bands.count
            && zip(bands, preset.bands).allSatisfy { mine, theirs in
                var theirs = theirs
                theirs.id = mine.id
                return mine == theirs
            }
    }
}

/// Profiles keyed by Core Audio device UID, plus the user's presets, in one JSON file.
@MainActor
final class ProfileStore {
    private struct Contents: Codable {
        var profiles: [String: DeviceProfile] = [:]
        var presets: [Preset] = []
        /// Optional, so files saved before it existed still load.
        var hasExplainedCapture: Bool?
    }

    private let file: URL
    private var contents = Contents()
    private var pendingSave: Task<Void, Never>?

    var presets: [Preset] { contents.presets }
    /// Whether the user has been told why macOS is about to ask for permission.
    var hasExplainedCapture: Bool { contents.hasExplainedCapture ?? false }

    init(directory: URL) {
        file = directory.appending(path: "profiles.json")
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            contents = try JSONDecoder().decode(Contents.self, from: data)
        } catch {
            // Keep the unreadable file instead of overwriting it on the next save.
            let backup = directory.appending(path: "profiles-unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: backup)
            log.error("Profiles could not be read and were set aside: \(error.localizedDescription)")
        }
    }

    func profile(for device: OutputDevice) -> DeviceProfile {
        if let known = contents.profiles[device.uid] { return known }
        // Same speaker, different USB port.
        if let moved = contents.profiles.sorted(by: { $0.key < $1.key }).first(where: { $0.value.matchKey == device.matchKey }) {
            return moved.value
        }
        var profile = DeviceProfile(matchKey: device.matchKey)
        if device.isOra, device.transport == .usb {
            profile.apply(.ora)
            profile.isEnabled = true
        }
        return profile
    }

    func setProfile(_ profile: DeviceProfile, for device: OutputDevice) {
        contents.profiles[device.uid] = profile
        scheduleSave()
    }

    func savePreset(_ preset: Preset) {
        contents.presets.removeAll { $0.name == preset.name }
        contents.presets.append(preset)
        scheduleSave()
    }

    func deletePreset(named name: String) {
        contents.presets.removeAll { $0.name == name }
        scheduleSave()
    }

    func setCaptureExplained() {
        contents.hasExplainedCapture = true
        scheduleSave()
    }

    /// Dragging a band edits the profile many times a second; write once it settles.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(contents).write(to: file, options: .atomic)
        } catch {
            log.error("Saving profiles failed: \(error.localizedDescription)")
        }
    }
}
