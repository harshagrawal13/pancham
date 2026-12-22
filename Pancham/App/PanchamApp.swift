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
        .handlesExternalEvents(matching: ["*"])
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
