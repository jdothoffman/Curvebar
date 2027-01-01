import AppKit
import AudioCore
import Observation
import SwiftUI

@main
struct CurvebarApp: App {
    @State private var controller = AudioController(directory: Self.dataDirectory)
    @State private var loginItem = LoginItem()
    @State private var typing = TypingMonitor()
    @AppStorage(PlayerView.isShownKey) private var showsPlayer = false

    var body: some Scene {
        Window("Curvebar", id: "editor") {
            EditorView(controller: controller)
                // Wide enough for the sidebar beside a peak band, the band type with the most controls.
                .frame(minWidth: 980, minHeight: 540)
                // A menu-bar app normally has no Dock icon or menus; give it both while the editor is open.
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    #if DEBUG
                    // `-startProcessing YES` runs the engine without a click, for scripted checks.
                    if UserDefaults.standard.bool(forKey: "startProcessing") {
                        controller.profile?.isEnabled = true
                        controller.continueToPermission()
                    }
                    #endif
                }
                .onDisappear {
                    NSApp.setActivationPolicy(.accessory)
                    controller.isBypassed = false  // the button to switch back just went away
                }
                .background { MinimizeToMenuBar().allowsHitTesting(false) }
        }
        .defaultSize(width: 1000, height: 620)
        .commands {
            CommandGroup(after: .appInfo) { LoginItemToggle(loginItem: loginItem) }
            CommandGroup(replacing: .undoRedo) { UndoCommands(controller: controller, typing: typing) }
            CommandGroup(before: .sidebar) {
                CompareCommand(controller: controller)
                Button(showsPlayer ? "Hide Now Playing" : "Show Now Playing") { showsPlayer.toggle() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
            }
            // Minimizing puts the editor away in the menu bar rather than the Dock.
            CommandGroup(replacing: .windowSize) {
                Button("Minimize to Menu Bar") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("m")
                Button("Zoom") { NSApp.keyWindow?.zoom(nil) }
            }
            CommandGroup(replacing: .help) {
                Link("Curvebar Support", destination: Website.support)
                Link("Privacy Policy", destination: Website.privacy)
            }
        }

        MenuBarExtra {
            MenuView(controller: controller)
        } label: {
            MenuBarIcon(controller: controller)
                .accessibilityLabel("Curvebar")
        }
        .menuBarExtraStyle(.window)
    }

    /// `-profileFolder Name` keeps development runs away from real profiles.
    private static var dataDirectory: URL {
        let folder = UserDefaults.standard.string(forKey: "profileFolder") ?? "Curvebar"
        return .applicationSupportDirectory.appending(path: folder, directoryHint: .isDirectory)
    }
}

/// Undo and redo for the curve, or for the text while something is being typed.
private struct UndoCommands: View {
    let controller: AudioController
    let typing: TypingMonitor

    var body: some View {
        Button("Undo") {
            if let text = typing.undoManager { text.undo() } else { controller.undo() }
        }
        .keyboardShortcut("z")
        .disabled(!controller.canUndo && !typing.isActive)
        Button("Redo") {
            if let text = typing.undoManager { text.redo() } else { controller.redo() }
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(!controller.canRedo && !typing.isActive)
    }
}

/// Knows whether text in a field has been changed and not yet entered.
@MainActor @Observable
private final class TypingMonitor {
    private(set) var isActive = false

    /// The text's own undo, while there is something typed.
    var undoManager: UndoManager? {
        isActive ? (NSApp.keyWindow?.firstResponder as? NSTextView)?.undoManager : nil
    }

    init() {
        for (name, isActive) in [(NSControl.textDidBeginEditingNotification, true), (NSControl.textDidEndEditingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isActive = isActive }
            }
        }
    }
}

private struct CompareCommand: View {
    @Bindable var controller: AudioController

    var body: some View {
        Toggle("Hear Original Sound", isOn: $controller.isBypassed)
            .keyboardShortcut("b")
            .disabled(controller.status != .running)
    }
}

/// Points the window's yellow button at Close, so minimizing leaves only the menu-bar icon.
private struct MinimizeToMenuBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let button = window.standardWindowButton(.miniaturizeButton) else { return }
            button.target = window
            button.action = #selector(NSWindow.performClose(_:))
            button.toolTip = "Minimize to menu bar"
        }
    }
}
