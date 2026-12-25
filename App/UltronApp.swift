import SwiftUI

@main
struct UltronApp: App {
    @StateObject private var assistant = Assistant()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(assistant)
                .preferredColorScheme(.dark)
                .onAppear { assistant.start() }
                .onChange(of: scenePhase) { _, newPhase in
                    // "Inactive" is ignored: it also happens for a moment when a permission box appears.
                    if newPhase == .active { assistant.scene(active: true) }
                    if newPhase == .background { assistant.scene(active: false) }
                }
        }
    }
}
