import AppKit
import AudioCore
import SwiftUI

extension OutputDevice {
    var symbol: String {
        if isOra { return "hifispeaker.2" }
        return switch transport {
        case .builtIn: "laptopcomputer"
        case .usb: "hifispeaker"
        case .bluetooth: "headphones"
        case .display: "display"
        case .airPlay: "airplayaudio"
        case .virtual: "waveform"
        case .aggregate: "square.stack.3d.up"
        case .other: "speaker.wave.2"
        }
    }

    var detail: String {
        let rate = (sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))
        return "\(transport.label) · \(rate) kHz"
    }
}

func decibels(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " dB"
}

struct PresetMenu: View {
    let controller: AudioController
    @Binding var profile: DeviceProfile
    @State private var isNaming = false
    @State private var newName = ""

    private var label: String {
        guard let name = profile.presetName else { return "Custom" }
        guard let preset = (Preset.builtIn + controller.userPresets).first(where: { $0.name == name }) else { return "Custom" }
        return profile.matches(preset) ? name : "\(name) (edited)"
    }

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Menu(label) {
            ForEach(Preset.general) { preset in
                Button(preset.name) { profile.apply(preset) }
            }
            Section("Music") {
                ForEach(Preset.music) { preset in
                    Button(preset.name) { profile.apply(preset) }
                }
            }
            if !controller.userPresets.isEmpty {
                Section("My presets") {
                    ForEach(controller.userPresets) { preset in
                        Button(preset.name) { profile.apply(preset) }
                    }
                }
            }
            Divider()
            Button("Save as preset…") {
                newName = ""
                isNaming = true
            }
            if !controller.userPresets.isEmpty {
                Menu("Delete preset") {
                    ForEach(controller.userPresets) { preset in
                        Button(preset.name, role: .destructive) { controller.deletePreset(preset) }
                    }
                }
            }
        }
        .accessibilityLabel("Preset: \(label)")
        .glassButton()
        .alert("Save preset", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Save") { controller.savePreset(named: trimmedName) }
                .disabled(trimmedName.isEmpty || Preset.builtIn.contains { $0.name == trimmedName })
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the bands and gain. Using the name of one of your presets replaces it.")
        }
    }
}

/// The same volume the keyboard keys change. Says so when the device keeps volume to itself.
struct VolumeRow: View {
    let controller: AudioController

    var body: some View {
        if let volume = controller.volume {
            let isMuted = controller.isMuted == true
            HStack(spacing: 8) {
                Button {
                    controller.setMuted(!isMuted)
                } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: volume)
                        .frame(width: 22)
                }
                .buttonStyle(.borderless)
                .disabled(controller.isMuted == nil)
                .accessibilityLabel(isMuted ? "Unmute" : "Mute")
                .help(isMuted ? "Unmute" : "Mute")
                Slider(value: Binding(get: { volume }, set: { controller.setVolume($0) }), in: 0...1)
                    .opacity(isMuted ? 0.5 : 1)
                    .accessibilityLabel("Volume")
                Text(isMuted ? "Muted" : volume.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            }
        } else {
            Text("Use the volume control on the device itself.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// What the engine is doing, and the way out when it's stuck.
struct StatusView: View {
    let controller: AudioController
    @State private var showsPermissionHelp = false

    var body: some View {
        Group {
            switch controller.status {
            case .off:
                EmptyView()
            case .needsExplanation:
                // Apple asks for a single button here, not named "Allow", and no way around the system's question.
                VStack(alignment: .leading, spacing: 6) {
                    Text("macOS will ask to record your system audio").fontWeight(.semibold)
                    Text("That’s how Curvebar hears the sound it equalizes. Audio is processed live on this Mac and never saved or sent anywhere. If you don’t allow it, your sound keeps playing as usual, without the EQ.")
                        .foregroundStyle(.secondary)
                        .wrapping()
                    Button("Continue") { controller.continueToPermission() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            case .starting:
                Text("Starting…").foregroundStyle(.secondary)
            case .running:
                if controller.isBypassed {
                    Label("Original sound, same loudness", systemImage: "circle")
                        .labelStyle(StatusLabelStyle(color: .secondary))
                } else {
                    Label("Processing", systemImage: "circle.fill")
                        .labelStyle(StatusLabelStyle(color: .green))
                }
            case .waitingForAudio:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Waiting for sound", systemImage: "circle.fill")
                        .labelStyle(StatusLabelStyle(color: .orange))
                    if showsPermissionHelp {
                        Text("If something is playing, Curvebar needs System Audio Recording permission.")
                            .foregroundStyle(.secondary)
                            .wrapping()
                        HStack {
                            Link("Open Settings", destination: URL(
                                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                            Button("Try again") { controller.retry() }.buttonStyle(.link)
                        }
                    }
                }
                .task {
                    showsPermissionHelp = false
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { showsPermissionHelp = true }
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 6) {
                    Label("Not processing", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(message).foregroundStyle(.secondary).wrapping()
                    Button("Try again") { controller.retry() }.buttonStyle(.link)
                }
            }
        }
        .font(.callout)
    }
}

private struct StatusLabelStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7)).foregroundStyle(color)
            configuration.title.foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// Shows the whole text over several lines. The least width matters: when a window works out its smallest size,
    /// text without one wraps a letter per line and makes the window thousands of points tall.
    func wrapping() -> some View {
        frame(minWidth: 220, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    /// Glass lens on macOS 26 and later. The window behind it stays opaque.
    @ViewBuilder
    func glassPlate(cornerRadius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(Color.primary.opacity(0.05), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
        }
    }

    @ViewBuilder
    func glassCapsule(tint: Color?) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(), in: Capsule())
        } else {
            background((tint ?? .primary).opacity(tint == nil ? 0.08 : 0.18), in: Capsule())
        }
    }

    @ViewBuilder
    func glassButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }
}

/// Keeps the window solid. Glass is for controls, not for seeing the desktop through the app.
struct OpaqueWindowFix: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Anchor: NSView {
        private var didPin = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            didPin = false
            pin()
        }

        private func pin() {
            guard !didPin, let window else { return }
            didPin = true
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
            let roots = [window.contentView].compactMap { $0 } + (window.contentView?.subviews ?? [])
            for case let effect as NSVisualEffectView in roots {
                effect.blendingMode = .withinWindow
                effect.material = .windowBackground
            }
        }
    }
}
