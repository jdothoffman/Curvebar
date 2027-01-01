import AudioCore
import SwiftUI

/// The EQ curve over a live spectrum, with a handle to drag for each band.
struct CurveView: View {
    let controller: AudioController
    @Binding var profile: DeviceProfile
    @Binding var selection: EQBand.ID?
    /// Goes back to false even if the drag is interrupted.
    @GestureState private var isDragging = false

    private static let dbRange = 18.0
    private static let gridFrequencies: [Double] = [20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 20_000]
    private static let curveFrequencies = (0...240).map { 20 * pow(1000, Double($0) / 240) }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                if controller.current?.isOra == true { lowLimit(size) }
                grid(size)
                if let renderer = controller.renderer, let rate = controller.current?.sampleRate {
                    SpectrumView(renderer: renderer, sampleRate: rate)
                }
                // Faded while comparing: the spectrum then shows the original sound.
                Group {
                    curve(size)
                    ForEach(Array(profile.bands.enumerated()), id: \.element.id) { index, band in
                        handle(index, band, size)
                    }
                }
                .opacity(controller.isBypassed ? 0.3 : 1)
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2).onEnded { tap in
                    guard profile.bands.count < EQSettings.maxBands else { return }
                    let band = EQBand(.peak, frequency(tap.location.x, size), gain: gain(tap.location.y, size))
                    profile.bands.append(band)
                    selection = band.id
                })
            .coordinateSpace(.named("curve"))
        }
        .opacity(profile.isEnabled ? 1 : 0.5)
        .onChange(of: isDragging) { if !isDragging { controller.isAdjusting = false } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Equalizer curve")
    }

    // MARK: Layers

    private func grid(_ size: CGSize) -> some View {
        Canvas { context, _ in
            for f in Self.gridFrequencies.dropFirst().dropLast() {
                let line = Path { $0.move(to: CGPoint(x: x(f, size), y: 0)); $0.addLine(to: CGPoint(x: x(f, size), y: size.height)) }
                context.stroke(line, with: .color(.primary.opacity(0.07)))
                let text = f < 1_000 ? "\(Int(f))" : "\(Int(f / 1_000))k"
                context.draw(
                    Text(text).font(.caption2).foregroundStyle(.secondary),
                    at: CGPoint(x: x(f, size), y: size.height - 10))
            }
            for db in stride(from: -12.0, through: 12, by: 6) {
                let line = Path { $0.move(to: CGPoint(x: 0, y: y(db, size))); $0.addLine(to: CGPoint(x: size.width, y: y(db, size))) }
                context.stroke(line, with: .color(.primary.opacity(db == 0 ? 0.2 : 0.07)))
                context.draw(
                    Text(db.formatted(.number.sign(strategy: .always(includingZero: false))))
                        .font(.caption2).foregroundStyle(.secondary),
                    at: CGPoint(x: 8, y: y(db, size) - 8), anchor: .leading)
            }
        }
        .accessibilityHidden(true)
    }

    /// Below this the Ora itself makes no sound: its drivers stop at 70 Hz, or at 100 Hz with a sub attached.
    private func lowLimit(_ size: CGSize) -> some View {
        let width = x(profile.hasSubwoofer ? 100 : 70, size)
        return Text(profile.hasSubwoofer ? "Subwoofer" : "Below Ora’s range")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.top, 8)
            .frame(width: width, height: size.height, alignment: .top)
            .background(.primary.opacity(0.05))
    }

    private func curve(_ size: CGSize) -> some View {
        let response = profile.settings.response(
            at: Self.curveFrequencies, sampleRate: controller.current?.sampleRate ?? 48_000)
        let line = Path { path in
            for (f, db) in zip(Self.curveFrequencies, response) {
                let point = CGPoint(x: x(f, size), y: y(max(db, -Self.dbRange * 2), size))
                if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        let fill = Path { path in
            path.addPath(line)
            path.addLine(to: CGPoint(x: size.width, y: y(0, size)))
            path.addLine(to: CGPoint(x: 0, y: y(0, size)))
        }
        return ZStack {
            fill.fill(.tint.opacity(0.15))
            line.stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func handle(_ index: Int, _ band: EQBand, _ size: CGSize) -> some View {
        let isSelected = selection == band.id
        let isActive = profile.settings.bands[index].isOn
        return Text("\(index + 1)")
            .font(.caption2.bold().monospacedDigit())
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: 22, height: 22)
            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.background), in: Circle())
            .overlay(Circle().strokeBorder(.tint, lineWidth: 2))
            .opacity(isActive ? 1 : 0.4)
            .contentShape(Circle().inset(by: -6))
            .position(x: x(band.frequency, size), y: y(band.kind.hasGain ? band.gain : 0, size))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("curve"))
                .updating($isDragging) { _, isDragging, _ in isDragging = true }
                .onChanged { drag in
                    selection = band.id
                    guard hypot(drag.translation.width, drag.translation.height) > 2,
                        let i = profile.bands.firstIndex(where: { $0.id == band.id })
                    else { return }
                    controller.isAdjusting = true
                    profile.bands[i].frequency = frequency(drag.location.x, size)
                    if band.kind.hasGain { profile.bands[i].gain = gain(drag.location.y, size) }
                })
            .accessibilityElement()
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel("Band \(index + 1), \(band.kind.label), \(Int(band.frequency)) hertz")
            .accessibilityValue(band.kind.hasGain ? decibels(band.gain) : "")
            .accessibilityAction { selection = band.id }
            .accessibilityAdjustableAction { direction in
                guard band.kind.hasGain, let i = profile.bands.firstIndex(where: { $0.id == band.id }) else { return }
                profile.bands[i].gain = (band.gain + (direction == .increment ? 0.5 : -0.5)).clamped(to: EQBand.gainRange)
            }
    }

    // MARK: Coordinates

    private func x(_ frequency: Double, _ size: CGSize) -> Double { size.width * log10(frequency / 20) / 3 }
    private func y(_ db: Double, _ size: CGSize) -> Double { size.height * (0.5 - db / (2 * Self.dbRange)) }

    private func frequency(_ x: Double, _ size: CGSize) -> Double {
        (20 * pow(1000, x / size.width)).clamped(to: EQBand.frequencyRange).rounded()
    }

    private func gain(_ y: Double, _ size: CGSize) -> Double {
        let db = ((0.5 - y / size.height) * 2 * Self.dbRange * 10).rounded() / 10
        return db.clamped(to: EQBand.gainRange)
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}

private struct SpectrumView: View {
    let renderer: Renderer
    let sampleRate: Double
    @State private var analyzer = SpectrumAnalyzer()
    @State private var isVisible = false

    var body: some View {
        // SwiftUI keeps animating closed and hidden windows, so stop the clock ourselves.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isVisible)) { timeline in
            Canvas { context, size in
                _ = timeline.date
                let levels = analyzer.update(from: renderer, sampleRate: sampleRate)
                let peaks = analyzer.peaks
                // The shadow a peak leaves behind: stacked layers, so it thins out toward the top.
                for reach: Float in [1, 0.7, 0.4] {
                    let trail = zip(levels, peaks).map { $0 + ($1 - $0) * reach }
                    var shadow = outline(trail, size)
                    shadow.addPath(outline(levels, size))
                    context.fill(shadow, with: .style(.tint.opacity(0.12)), style: FillStyle(eoFill: true))
                }
                context.fill(outline(levels, size), with: .color(.primary.opacity(0.12)))
            }
        }
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .accessibilityHidden(true)
    }

    private func outline(_ levels: [Float], _ size: CGSize) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (i, level) in levels.enumerated() {
            path.addLine(to: CGPoint(
                x: size.width * Double(i) / Double(levels.count - 1),
                y: size.height * Double(level / SpectrumAnalyzer.floor)))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }
}

/// Reports whether any part of the enclosing window is on screen.
private struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = { isVisible = $0 }
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onChange: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(report),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            // Not during the current view update.
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        @objc private func report() { onChange(window?.occlusionState.contains(.visible) ?? false) }
    }
}
