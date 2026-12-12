import AppKit
import AudioCore
import SwiftUI

struct MenuView: View {
    @Bindable var controller: AudioController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let device = controller.current, let profile = Binding($controller.profile), device.canProcess {
                HStack {
                    Text(device.name).font(.headline).lineLimit(1)
                    Spacer()
                    Toggle("EQ", isOn: profile.isEnabled).toggleStyle(.switch).controlSize(.small)
                }
                StatusView(controller: controller)
                VolumeRow(controller: controller)
                CurveView(controller: controller, profile: profile)
                    .frame(height: 80)
                    .padding(4)
                    .glassPlate(cornerRadius: 12)
                HStack {
                    Text("Preset")
                    Spacer()
                    PresetMenu(controller: controller, profile: profile).fixedSize()
                }
                HStack {
                    Text("Gain")
                    Slider(value: profile.gain, in: EQSettings.gainRange).accessibilityLabel("Gain")
                    Text(decibels(profile.wrappedValue.gain))
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                }
                Divider()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Output").font(.caption).foregroundStyle(.secondary).padding(.bottom, 2)
                ForEach(controller.devices) { device in
                    DeviceRow(device: device, isCurrent: device.uid == controller.current?.uid) {
                        controller.select(device)
                    }
                }
            }
            Divider()
            HStack {
                Button("Open Equalizer") {
                    openWindow(id: "editor")
                    NSApp.activate()
                }
                .glassButton(prominent: true)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(Color(nsColor: .windowBackgroundColor))
        .background { OpaqueWindowFix().allowsHitTesting(false) }
    }
}

private struct DeviceRow: View {
    let device: OutputDevice
    let isCurrent: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: device.symbol).frame(width: 20)
                Text(device.name).lineLimit(1)
                Spacer()
                if isCurrent { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .deviceChrome(isCurrent: isCurrent, isHovered: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(device.detail)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private extension View {
    @ViewBuilder
    func deviceChrome(isCurrent: Bool, isHovered: Bool) -> some View {
        if isCurrent {
            glassPlate(cornerRadius: 8, tint: .accentColor)
        } else if isHovered {
            background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            self
        }
    }
}
