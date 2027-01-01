import Foundation
import Testing

@testable import AudioCore

struct EngineLockTests {
    let file = FileManager.default.temporaryDirectory.appending(path: "CurvebarTests-\(UUID()).lock")

    @Test func onlyOneCopyHoldsTheLock() {
        defer { try? FileManager.default.removeItem(at: file) }
        let first = EngineLock(file: file), second = EngineLock(file: file)
        #expect(first.acquire())
        #expect(first.acquire())  // asking again is fine
        #expect(!second.acquire())
        first.release()
        #expect(second.acquire())
        #expect(!first.acquire())
    }

    @Test func lockEndsWithItsOwner() {
        defer { try? FileManager.default.removeItem(at: file) }
        var first: EngineLock? = EngineLock(file: file)
        #expect(first?.acquire() == true)
        first = nil
        #expect(EngineLock(file: file).acquire())
    }

    @Test func brokenLockDoesNotBlockTheEQ() {
        let missing = file.appending(path: "no/such/folder")
        #expect(EngineLock(file: missing).acquire())
    }
}
