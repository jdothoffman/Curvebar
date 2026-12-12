import AudioCore
import SwiftUI

@main
struct AudioOSApp: App {
    @State private var controller = AudioController(directory: Self.dataDirectory)

    var body: some Scene {
        Window("AudioOS", id: "editor") {
            EditorView(controller: controller)
                .frame(minWidth: 820, minHeight: 540)
                // A menu-bar app normally has no Dock icon or menus; give it both while the editor is open.
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    #if DEBUG
                    // `-startProcessing YES` runs the engine without a click, for scripted checks.
                    if UserDefaults.standard.bool(forKey: "startProcessing") { controller.profile?.isEnabled = true }
                    #endif
                }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .defaultSize(width: 960, height: 620)

        MenuBarExtra("AudioOS", systemImage: "slider.vertical.3") {
            MenuView(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }

    /// `-profileFolder Name` keeps development runs away from real profiles.
    private static var dataDirectory: URL {
        let folder = UserDefaults.standard.string(forKey: "profileFolder") ?? "AudioOS"
        return .applicationSupportDirectory.appending(path: folder, directoryHint: .isDirectory)
    }
}
