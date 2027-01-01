import Foundation
import OSLog

private let log = Logger(subsystem: "app.curvebar", category: "lock")

/// Lets one copy of the app process sound at a time. Two would each mute the other, and the Mac would go silent.
/// The system releases the lock when its owner quits or crashes.
final class EngineLock {
    /// In the sandbox this folder belongs to the bundle ID, so every copy of the app finds the same file.
    static let sharedFile = FileManager.default.temporaryDirectory.appending(path: "app.curvebar.engine.lock")

    private let file: URL
    private var descriptor: Int32?

    init(file: URL = EngineLock.sharedFile) { self.file = file }

    deinit { release() }

    /// False only if another copy holds the lock. If the lock itself doesn't work, the EQ still should.
    func acquire() -> Bool {
        guard descriptor == nil else { return true }
        let opened = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard opened >= 0 else {
            log.error("Could not open the lock file: \(errno)")
            return true
        }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            let reason = errno
            close(opened)
            if reason != EWOULDBLOCK { log.error("Could not lock: \(reason)") }
            return reason != EWOULDBLOCK
        }
        descriptor = opened
        return true
    }

    func release() {
        guard let descriptor else { return }
        close(descriptor)
        self.descriptor = nil
    }
}
