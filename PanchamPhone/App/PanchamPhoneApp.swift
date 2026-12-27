import SwiftUI

@main
struct PanchamPhoneApp: App {
    @State private var prefs = Preferences()
    @State private var session = AuthSession()

    init() {
        // The large title over the songs, in the face of the other titles.
        let system = UIFont.systemFont(ofSize: Theme.TextSize.display.rawValue)
        let serif = system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: system.pointSize) }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif ?? system, .foregroundColor: UIColor(Theme.ink)]
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let account = session.account {
                    PhoneLibrary(session: session, account: account, prefs: prefs)
                        .id("\(account.id.uuidString)-\(account.isAdmin)")
                } else {
                    LoginView(session: session)
                }
            }
            .tint(Theme.accent)
            .onOpenURL { prefs.enqueueOpenURL($0) }
        }
    }
}
