import Foundation
import Testing

@testable import AudioCore

@MainActor
struct EditHistoryTests {
    private func profile(gain: Double) -> DeviceProfile {
        var profile = DeviceProfile(matchKey: "")
        profile.gain = gain
        return profile
    }

    @Test func goesBackAndForward() {
        var history = EditHistory()
        history.record(profile(gain: 0))
        history.record(profile(gain: 1))
        #expect(history.undo(from: profile(gain: 2))?.gain == 1)
        #expect(history.undo(from: profile(gain: 1))?.gain == 0)
        #expect(history.undo(from: profile(gain: 0)) == nil)
        #expect(history.redo(from: profile(gain: 0))?.gain == 1)
        #expect(history.redo(from: profile(gain: 1))?.gain == 2)
        #expect(history.redo(from: profile(gain: 2)) == nil)
    }

    @Test func aNewEditDropsRedo() {
        var history = EditHistory()
        history.record(profile(gain: 0))
        _ = history.undo(from: profile(gain: 1))
        history.record(profile(gain: 0))
        #expect(history.redoSteps.isEmpty && history.undoSteps.count == 1)
    }

    @Test func eachDragIsOneStep() {
        var history = EditHistory()
        for gain in 0..<50 { history.record(profile(gain: Double(gain)), merging: true) }
        history.endMerging(at: profile(gain: 50))
        for gain in 50..<60 { history.record(profile(gain: Double(gain)), merging: true) }
        history.endMerging(at: profile(gain: 60))
        #expect(history.undoSteps.map(\.gain) == [0, 50])
    }

    @Test func aDragBackToTheStartLeavesNoStep() {
        var history = EditHistory()
        history.record(profile(gain: 0), merging: true)
        history.record(profile(gain: 3), merging: true)
        history.endMerging(at: profile(gain: 0))
        #expect(history.undoSteps.isEmpty)
    }

    @Test func oldStepsAreForgotten() {
        var history = EditHistory()
        for gain in 0..<(EditHistory.limit + 5) { history.record(profile(gain: Double(gain))) }
        #expect(history.undoSteps.count == EditHistory.limit && history.undoSteps[0].gain == 5)
    }

    /// Uses whatever output this Mac has, but never turns processing on, so nothing audible changes.
    @Test func undoBringsBackTheCurveBeforeAPreset() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "CurvebarTests-\(UUID())")
        let controller = AudioController(directory: directory)
        guard controller.current != nil, controller.profile?.isEnabled == false else { return }
        #expect(!controller.canUndo)
        let band = EQBand(.peak, 500, gain: 4)
        controller.profile?.bands = [band]
        controller.profile?.apply(.warm)
        controller.undo()
        #expect(controller.profile?.bands == [band])
        controller.redo()
        #expect(controller.profile?.presetName == Preset.warm.name && !controller.canRedo)
        controller.undo()

        // A drag, then the two things that are not steps.
        controller.isAdjusting = true
        for gain in 1...20 { controller.profile?.gain = Double(gain) / 2 }
        controller.isAdjusting = false
        controller.savePreset(named: "Mine")
        controller.undo()
        #expect(controller.profile?.gain == 0 && controller.profile?.bands == [band])
        controller.undo()
        #expect(controller.profile?.bands.isEmpty == true && !controller.canUndo)
    }
}
