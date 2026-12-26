import SwiftUI

@main
struct PanchamApp: App {
    @State private var prefs = Preferences()

    var body: some Scene {
        WindowGroup {
            RootView(prefs: prefs)
                .onOpenURL { url in
                    prefs.enqueueOpenURL(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 880)
        .handlesExternalEvents(matching: ["*"])
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
