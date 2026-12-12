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
            case .starting:
                Text("Starting…").foregroundStyle(.secondary)
            case .running:
                Label("Processing", systemImage: "circle.fill")
                    .labelStyle(StatusLabelStyle(color: .green))
            case .waitingForAudio:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Waiting for sound", systemImage: "circle.fill")
                        .labelStyle(StatusLabelStyle(color: .orange))
                    if showsPermissionHelp {
                        Text("If something is playing, Curvebar needs System Audio Recording permission.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
                    Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
    /// Glass lens on macOS 26 and later. The window behind it stays opaque.
    @ViewBuilder
    func glassPlate(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        if #available(macOS 26, *) {
            lens(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), tint: tint, interactive: false)
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            background(tint?.opacity(0.16) ?? Color.primary.opacity(0.05), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
        }
    }

    @ViewBuilder
    func glassCapsule(tint: Color) -> some View {
        if #available(macOS 26, *) {
            lens(Capsule(), tint: tint, interactive: true)
        } else {
            background(tint.opacity(0.18), in: Capsule())
        }
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    @available(macOS 26, *)
    private func lens<S: Shape>(_ shape: S, tint: Color?, interactive: Bool) -> some View {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glassEffect(glass, in: shape)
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
