import CoreAudio
import Foundation

struct HALError: Error, LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? {
        let bytes = withUnsafeBytes(of: status.bigEndian, Array.init)
        let printable = bytes.allSatisfy { (32..<127).contains($0) }
        let code = printable ? "'\(String(decoding: bytes, as: UTF8.self))'" : "\(status)"
        return "\(operation) failed (\(code))"
    }
}

func check(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else { throw HALError(operation: operation, status: status) }
}

/// Typed access to Core Audio object properties.
enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Only for trivial types (integers, floats, C structs).
    static func value<T: BitwiseCopyable>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, default initial: T
    ) throws -> T {
        var address = address(selector, scope)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result), "Read \(name(selector))")
        return result
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    static func ids(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = address(selector, scope)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size), "Size \(name(selector))")
        var result = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result), "Read \(name(selector))")
        return Array(result.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func set<T: BitwiseCopyable>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, to value: T
    ) throws {
        var address = address(selector, scope)
        var value = value
        try check(
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value),
            "Set \(name(selector))")
    }

    static func isSettable(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope
    ) -> Bool {
        var address = address(selector, scope)
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &address)
            && AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    static func device(uid: String) throws -> AudioObjectID {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var qualifier = uid as CFString
        let status = withUnsafeMutablePointer(to: &qualifier) {
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        try check(status, "Find device")
        guard device != kAudioObjectUnknown else {
            throw HALError(operation: "Find device", status: kAudioHardwareBadDeviceError)
        }
        return device
    }

    /// The HAL object for this process. Required so the tap can exclude our own output.
    static func currentProcess() throws -> AudioObjectID {
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process),
            "Find own audio process")
        guard process != kAudioObjectUnknown else {
            throw HALError(operation: "Find own audio process", status: kAudioHardwareBadObjectError)
        }
        return process
    }

    /// The other apps with their output running. An app Core Audio won't tell us about counts as playing, and nil
    /// means it won't tell us anything. Takes about 20 ms, so don't ask all the time.
    static func othersPlaying() -> Set<AudioObjectID>? {
        guard let own = try? currentProcess(), let all = try? ids(system, kAudioHardwarePropertyProcessObjectList)
        else { return nil }
        return Set(all.filter { process in
            guard process != own else { return false }
            return (try? value(process, kAudioProcessPropertyIsRunningOutput, default: UInt32(0))) != 0
        })
    }

    private static func name(_ selector: AudioObjectPropertySelector) -> String {
        String(decoding: withUnsafeBytes(of: selector.bigEndian, Array.init), as: UTF8.self)
    }
}

/// A property listener on the main queue, removed when released.
final class HALListener {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, handler: @escaping @MainActor () -> Void
    ) {
        self.object = object
        address = HAL.address(selector, scope)
        block = { _, _ in MainActor.assumeIsolated { handler() } }
        AudioObjectAddPropertyListenerBlock(object, &address, .main, block)
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
    }
}
