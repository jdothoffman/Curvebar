import Foundation

/// The curves to go back to, and forward to again, for one device.
struct EditHistory {
    static let limit = 100
    private(set) var undoSteps: [DeviceProfile] = []
    private(set) var redoSteps: [DeviceProfile] = []
    private var isMerging = false

    /// Call with the profile as it was before an edit. While `merging`, everything after the first edit joins its step.
    mutating func record(_ before: DeviceProfile, merging: Bool = false) {
        defer { isMerging = merging }
        if merging, isMerging { return }
        undoSteps.append(before)
        if undoSteps.count > Self.limit { undoSteps.removeFirst() }
        redoSteps = []
    }

    /// The drag is over. One that ended where it began leaves no step.
    mutating func endMerging(at current: DeviceProfile) {
        if isMerging, undoSteps.last?.hasSameCurve(as: current) == true { undoSteps.removeLast() }
        isMerging = false
    }

    mutating func undo(from current: DeviceProfile) -> DeviceProfile? {
        guard let step = undoSteps.popLast() else { return nil }
        redoSteps.append(current)
        return step
    }

    mutating func redo(from current: DeviceProfile) -> DeviceProfile? {
        guard let step = redoSteps.popLast() else { return nil }
        undoSteps.append(current)
        return step
    }
}

extension DeviceProfile {
    /// Everything undo covers: not the EQ switch, and not which preset the curve is named after.
    func hasSameCurve(as other: DeviceProfile) -> Bool {
        bands == other.bands && gain == other.gain && balance == other.balance && loudness == other.loudness
            && hasSubwoofer == other.hasSubwoofer
    }
}
