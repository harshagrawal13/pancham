import Foundation
import Observation

/// Lightweight app-wide state for queuing external Finder `.pancham` opens.
@MainActor @Observable
final class Preferences {
    private(set) var pendingOpenURLs: [URL] = []

    var pendingOpenURL: URL? {
        get { pendingOpenURLs.first }
        set {
            if let url = newValue {
                pendingOpenURLs.append(url)
            } else {
                pendingOpenURLs.removeAll()
            }
        }
    }

    func enqueueOpenURL(_ url: URL) {
        let std = url.standardizedFileURL
        if !pendingOpenURLs.contains(std) {
            pendingOpenURLs.append(std)
        }
    }

    func drainPendingOpenURLs() -> [URL] {
        let urls = pendingOpenURLs
        pendingOpenURLs.removeAll()
        return urls
    }
}
