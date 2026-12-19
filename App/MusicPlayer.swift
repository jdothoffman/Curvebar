import AppKit
import Observation

struct NowPlaying: Equatable, Sendable {
    var title = ""
    var artist = ""
    var album = ""
    var duration = 0.0
    var isPlaying = false
    var position = 0.0
    /// When `position` was read, so the view can carry it forward without asking Music again.
    var readAt = Date.now

    func isSameTrack(as other: NowPlaying?) -> Bool {
        title == other?.title && artist == other?.artist && album == other?.album
    }

    func position(at date: Date) -> Double {
        let elapsed = isPlaying ? max(0, date.timeIntervalSince(readAt)) : 0
        return min(position + elapsed, duration)
    }
}

/// What Apple Music is playing, and its transport. Asks for permission the first time `watch` finds Music open.
@MainActor @Observable
final class MusicPlayer {
    enum State: Equatable {
        case waiting, musicClosed, noAccess, stopped
        case track(NowPlaying)
    }

    private(set) var state = State.waiting
    private(set) var artwork: NSImage?
    @ObservationIgnored private var lastTrack: NowPlaying?
    @ObservationIgnored private var announced: NowPlaying?

    /// Follows Music until the surrounding task is cancelled.
    func watch() async {
        let observer = PlayerInfoObserver { [weak self] info in
            self?.announced = info
            Task { await self?.refresh() }
        }
        defer { observer.stop() }
        // Music announces every change. The slow poll covers scrubbing, and Music opening or closing.
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func playPause() { perform("PlPs") }
    func next() { perform("Next") }
    /// Restarts the song, or goes to the one before if it has only just begun.
    func previous() { perform("Back") }

    func openMusic() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MusicScript.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func perform(_ command: String) {
        Task {
            await MusicScript.run { MusicScript.command(command) }
            await refresh()
        }
    }

    private func refresh() async {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: MusicScript.bundleID).isEmpty else {
            show(.musicClosed)
            return
        }
        let status = await MusicScript.run { MusicScript.requestPermission() }
        guard status == noErr else {
            show(status == OSStatus(procNotFound) ? .musicClosed : .noAccess)
            return
        }
        guard var now = await MusicScript.run({ MusicScript.nowPlaying() }) else {
            show(.stopped)
            return
        }
        if now.title.isEmpty {
            // Music can't always describe a streamed song to a script, but it still announces the name.
            guard let announced else {
                show(.stopped)
                return
            }
            now.title = announced.title
            now.artist = announced.artist
            now.album = announced.album
            now.duration = announced.duration
        }
        // Streamed artwork can arrive after the song starts, so keep asking until there is some.
        if artwork == nil || !now.isSameTrack(as: lastTrack) {
            artwork = await MusicScript.run { MusicScript.artwork() }.flatMap(NSImage.init(data:))
        }
        lastTrack = now
        state = .track(now)
    }

    private func show(_ newState: State) {
        artwork = nil
        lastTrack = nil
        if state != newState { state = newState }
    }
}

/// Music's own "something changed" broadcast.
@MainActor
private final class PlayerInfoObserver: NSObject {
    private let onChange: (NowPlaying) -> Void

    init(onChange: @escaping (NowPlaying) -> Void) {
        self.onChange = onChange
        super.init()
        // By default these are held back while the app is in the background, where this one usually is.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(changed), name: .init("com.apple.Music.playerInfo"), object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    func stop() { DistributedNotificationCenter.default().removeObserver(self) }

    @objc private func changed(_ notification: Notification) {
        let info = notification.userInfo ?? [:]
        onChange(NowPlaying(
            title: info["Name"] as? String ?? "", artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "", duration: (info["Total Time"] as? Double ?? 0) / 1000))
    }
}

/// Apple events to Music. They block until it answers, so they run on their own queue.
enum MusicScript {
    static let bundleID = "com.apple.Music"
    private static let queue = DispatchQueue(label: "app.curvebar.music", qos: .userInitiated)

    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    /// Shows the system prompt if the user hasn't answered it yet, and waits for the answer.
    static func requestPermission(asking: Bool = true) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, asking)
    }

    static func command(_ id: String) { _ = send("hook", id, nil) }

    /// Nil when stopped. The title is empty if Music is playing something it can't describe.
    static func nowPlaying() -> NowPlaying? {
        guard let state = get(property("pPlS"))?.enumCodeValue, state != code("kPSS") else { return nil }
        let track = property("pTrk")
        return NowPlaying(
            title: get(property("pnam", of: track))?.stringValue ?? "",
            artist: get(property("pArt", of: track))?.stringValue ?? "",
            album: get(property("pAlb", of: track))?.stringValue ?? "",
            duration: get(property("pDur", of: track))?.doubleValue ?? 0,
            isPlaying: state != code("kPSp"),
            position: get(property("pPos"))?.doubleValue ?? 0)
    }

    static func artwork() -> Data? {
        let first = specifier("cArt", form: "indx", key: NSAppleEventDescriptor(int32: 1), of: property("pTrk"))
        return get(property("pRaw", of: first))?.data
    }

    private static func get(_ object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? { send("core", "getd", object) }

    private static func send(_ suite: String, _ id: String, _ object: NSAppleEventDescriptor?) -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(
            eventClass: code(suite), eventID: code(id), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let object { event.setParam(object, forKeyword: code("----")) }
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 3),
            reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0 == 0
        else { return nil }
        return reply.paramDescriptor(forKeyword: code("----"))
    }

    private static func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        specifier("prop", form: "prop", key: NSAppleEventDescriptor(typeCode: code(name)), of: container)
    }

    private static func specifier(
        _ kind: String, form: String, key: NSAppleEventDescriptor, of container: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(kind)), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}
