import AppKit
import AudioCore
import SwiftUI

struct EditorView: View {
    @Bindable var controller: AudioController
    @State private var selectedBand: EQBand.ID?
    @State private var columns = NavigationSplitViewVisibility.automatic
    @AppStorage(PlayerView.isShownKey) private var showsPlayer = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: Binding(
                get: { controller.current?.uid },
                set: { uid in
                    if let device = controller.devices.first(where: { $0.uid == uid }) { controller.select(device) }
                })
            ) {
                Section("Output") {
                    ForEach(controller.devices) { device in
                        Label {
                            VStack(alignment: .leading) {
                                Text(device.name)
                                Text(device.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: device.symbol)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    if showsPlayer { PlayerView() }
                    HStack(spacing: 14) {
                        Link("Privacy Policy", destination: Website.privacy)
                        Link("Support", destination: Website.support)
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let device = controller.current, let profile = Binding($controller.profile) {
                if device.canProcess {
                    detail(device, profile)
                } else {
                    ContentUnavailableView(
                        "Aggregate devices can’t be equalized", systemImage: device.symbol,
                        description: Text("Choose one of the devices it combines instead."))
                }
            } else {
                ContentUnavailableView("No output device", systemImage: "speaker.slash")
            }
        }
        .toolbar {
            Toggle("Now Playing", systemImage: "music.note", isOn: $showsPlayer)
                .help(showsPlayer ? "Hide Now Playing" : "Show Now Playing")
        }
        // The player lives in the sidebar, so bring that back if it was hidden.
        .onChange(of: showsPlayer) { if showsPlayer { columns = .all } }
        .toolbarBackground(.windowBackground, for: .windowToolbar)
        .background(Color(nsColor: .windowBackgroundColor))
        .background { OpaqueWindowFix().allowsHitTesting(false) }
    }

    private func detail(_ device: OutputDevice, _ profile: Binding<DeviceProfile>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.name).font(.title2.bold())
                    if controller.status == .off {
                        Text("EQ is off for this device").font(.callout).foregroundStyle(.secondary)
                    } else {
                        StatusView(controller: controller)
                    }
                }
                Spacer()
                PresetMenu(controller: controller, profile: profile).fixedSize()
                CompareButton(isBypassed: $controller.isBypassed)
                    .disabled(controller.status != .running)
                Toggle("EQ", isOn: profile.isEnabled).toggleStyle(.switch)
            }

            CurveView(controller: controller, profile: profile, selection: $selectedBand)
                .padding(8)
                .glassPlate(cornerRadius: 20)
                .help("Double-click to add a band")

            BandBar(profile: profile, selection: $selectedBand)
                .padding(12)
                .glassPlate()

            VStack(alignment: .leading, spacing: 14) {
                VolumeRow(controller: controller)
                levels(profile)
            }
            .padding(12)
            .glassPlate()

            if device.isOra { subwoofer(profile) }
        }
        .padding(20)
        .navigationTitle("Curvebar")
        .onChange(of: device.uid, initial: true) { selectedBand = profile.wrappedValue.bands.first?.id }
        // A preset, or undoing one, replaces the bands.
        .onChange(of: profile.wrappedValue.bands.map(\.id)) { _, ids in
            if let selectedBand, !ids.contains(selectedBand) { self.selectedBand = ids.first }
        }
    }

    private func levels(_ profile: Binding<DeviceProfile>) -> some View {
        HStack(spacing: 24) {
            LevelSlider("Gain", value: profile.gain, in: EQSettings.gainRange, text: decibels(profile.wrappedValue.gain), isAdjusting: $controller.isAdjusting)
                .help("Adjusts the level going into the EQ. Above 0 dB it adds volume beyond 100%; a limiter prevents clipping")
            LevelSlider("Loudness", value: profile.loudness, in: 0...1, text: profile.wrappedValue.loudness.formatted(.percent.precision(.fractionLength(0))), isAdjusting: $controller.isAdjusting)
                .help("Lifts bass and treble for quiet listening")
            LevelSlider("Balance", value: profile.balance, in: -1...1, text: balanceText(profile.wrappedValue.balance), isAdjusting: $controller.isAdjusting)
        }
    }

    private func balanceText(_ balance: Double) -> String {
        let percent = Int((abs(balance) * 100).rounded())
        return percent == 0 ? "Center" : "\(percent)% \(balance < 0 ? "left" : "right")"
    }

    private func subwoofer(_ profile: Binding<DeviceProfile>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Subwoofer connected to the Ora", isOn: profile.hasSubwoofer)
            if profile.wrappedValue.hasSubwoofer {
                Text("The Ora filters itself at 100 Hz, so bands below that now shape the sub. High-pass bands are off so the sub gets its full range.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Switches between the curve and the original sound as soon as it is pressed. A click stays switched; holding it
/// switches back on release.
private struct CompareButton: View {
    @Binding var isBypassed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @GestureState private var isPressed = false
    @State private var pressedAt = Date.distantPast

    var body: some View {
        Text("A/B")
            .fontWeight(.medium)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassCapsule(tint: isBypassed ? .accentColor : nil)
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            .gesture(
                DragGesture(minimumDistance: 0).updating($isPressed) { _, isPressed, _ in isPressed = true },
                isEnabled: isEnabled)
            .onChange(of: isPressed) {
                if isPressed {
                    pressedAt = .now
                    isBypassed.toggle()
                } else if Date.now.timeIntervalSince(pressedAt) > 0.4 {
                    isBypassed.toggle()
                }
            }
            .help("Click to switch between your curve and the original sound, or hold to compare (⌘B)")
            .accessibilityElement()
            .accessibilityLabel("Hear original sound")
            .accessibilityAddTraits(isBypassed ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { if isEnabled { isBypassed.toggle() } }
    }
}

private struct LevelSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: String
    @Binding var isAdjusting: Bool

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, text: String, isAdjusting: Binding<Bool>) {
        self.title = title
        _value = value
        self.range = range
        self.text = text
        _isAdjusting = isAdjusting
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(text).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.callout)
            // Snaps to the middle or the end, where these controls do nothing.
            Slider(value: Binding(get: { value }, set: { value = abs($0) < (range.upperBound - range.lowerBound) / 60 ? 0 : $0 }), in: range) { isAdjusting = $0 }
                .accessibilityLabel(title)
                .accessibilityValue(text)
        }
    }
}

/// Band chips plus the numbers for the selected one.
private struct BandBar: View {
    @Binding var profile: DeviceProfile
    @Binding var selection: EQBand.ID?

    private var index: Int? { profile.bands.firstIndex { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Array(profile.bands.enumerated()), id: \.element.id) { i, band in
                    let isSelected = band.id == selection
                    Button { selection = band.id } label: {
                        let title = Text("\(i + 1)")
                            .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                        if isSelected {
                            title.glassCapsule(tint: .accentColor)
                        } else {
                            title
                        }
                    }
                    .buttonStyle(.plain)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .accessibilityLabel("Band \(i + 1)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                Button("Add band", systemImage: "plus") {
                    let band = EQBand(.peak, 1_000)
                    profile.bands.append(band)
                    selection = band.id
                }
                .disabled(profile.bands.count >= EQSettings.maxBands)
                .labelStyle(.iconOnly)
                .glassButton()
                .help("Add band")
            }
            HStack(spacing: 16) {
                if let index, profile.bands.indices.contains(index) {
                    editor($profile.bands[index])
                    Spacer()
                    Button("Delete band", systemImage: "trash", role: .destructive) {
                        profile.bands.remove(at: index)
                        selection = profile.bands.isEmpty ? nil : profile.bands[min(index, profile.bands.count - 1)].id
                    }
                    .labelStyle(.iconOnly)
                    .help("Delete band")
                } else {
                    Text(profile.bands.isEmpty ? "Flat. Double-click the graph to add a band." : "Select a band to edit it.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 28)
        }
    }

    @ViewBuilder private func editor(_ band: Binding<EQBand>) -> some View {
        Toggle("On", isOn: band.isOn).toggleStyle(.checkbox)
        Picker("Type", selection: band.kind) {
            ForEach(EQBand.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        NumberField(title: "Frequency", unit: "Hz", value: band.frequency, range: EQBand.frequencyRange, digits: 0)
        if band.wrappedValue.kind.hasGain {
            NumberField(title: "Gain", unit: "dB", value: band.gain, range: EQBand.gainRange, digits: 1)
        }
        if band.wrappedValue.kind.hasBandwidth {
            NumberField(title: "Width", unit: "oct", value: band.bandwidth, range: EQBand.bandwidthRange, digits: 2)
        }
    }
}

private struct NumberField: View {
    let title: String
    let unit: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let digits: Int

    var body: some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            TextField(
                title,
                value: Binding(get: { value }, set: { value = $0.clamped(to: range) }),
                format: .number.precision(.fractionLength(0...digits)).grouping(.never)
            )
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 58)
            Text(unit).foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}
