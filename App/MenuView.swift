import AppKit
import AudioCore
import SwiftUI

/// The small panel under the menu-bar icon: output, volume, EQ and preset. The curve and gain live in the editor.
struct MenuView: View {
    @Bindable var controller: AudioController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                OutputMenu(controller: controller)
                Spacer(minLength: 4)
                if controller.current?.canProcess == true, let profile = Binding($controller.profile) {
                    Toggle("EQ", isOn: profile.isEnabled).toggleStyle(.switch).controlSize(.mini)
                }
            }
            VolumeRow(controller: controller)
            if controller.current?.canProcess == true, let profile = Binding($controller.profile) {
                StatusView(controller: controller)
                HStack {
                    Text("Preset").foregroundStyle(.secondary)
                    Spacer()
                    PresetMenu(controller: controller, profile: profile).fixedSize().controlSize(.small)
                }
            }
            Divider()
            HStack {
                Button("Equalizer…") {
                    openWindow(id: "editor")
                    NSApp.activate()
                }
                .controlSize(.small)
                .glassButton()
                Spacer()
                Group {
                    Link("Privacy Policy", destination: Website.privacy)
                        .padding(.trailing, 6)
                    Button("Quit") { NSApp.terminate(nil) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(Color(nsColor: .windowBackgroundColor))
        .background { OpaqueWindowFix().allowsHitTesting(false) }
    }
}

/// The current output's name; click it to switch to another output.
private struct OutputMenu: View {
    let controller: AudioController

    var body: some View {
        Menu {
            ForEach(controller.devices) { device in
                Button {
                    controller.select(device)
                } label: {
                    if device.uid == controller.current?.uid {
                        Label(device.name, systemImage: "checkmark")
                    } else {
                        Text(device.name)
                    }
                }
                .help(device.detail)
            }
        } label: {
            Label(controller.current?.name ?? "No output", systemImage: controller.current?.symbol ?? "speaker.slash")
                .font(.headline)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Output: \(controller.current?.name ?? "none")")
    }
}

/// The menu-bar icon: a speaker that fills with the volume and shows a slash when muted.
struct MenuBarIcon: View {
    let controller: AudioController

    var body: some View {
        if controller.isMuted == true {
            Image(systemName: "speaker.slash.fill")
        } else {
            Image(systemName: "speaker.wave.3.fill", variableValue: controller.volume ?? 1)
        }
    }
}
