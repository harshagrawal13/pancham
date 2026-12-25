import AppKit
import SwiftUI

/// Hears the keys pressed in this window before anything else does, unless a text field has them. The page has no
/// focus of its own to lose, so Space always plays and a swara always lands on the caret.
struct KeyMonitor: NSViewRepresentable {
    let window: PageWindow
    /// Returns whether the key was used.
    let onKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.page = window
        view.onKey = onKey
        window.window = view.window
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }

    final class MonitorView: NSView {
        var page: PageWindow?
        var onKey: ((NSEvent) -> Bool)?
        private var monitor: Any?
        private var sheetObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            page?.window = window
            guard let window else { return }
            // A new window, and one whose sheet has closed, may hand the keys to its first text field, the search.
            giveKeysToPage()
            sheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window,
                                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.giveKeysToPage() }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      !Self.isTyping(in: window),
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                      self.onKey?(event) == true else { return event }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let sheetObserver { NotificationCenter.default.removeObserver(sheetObserver) }
            monitor = nil
            sheetObserver = nil
        }

        private func giveKeysToPage() {
            DispatchQueue.main.async { [weak self] in self?.page?.takeKeys() }
        }

        /// Text that can only be selected, such as a song's title, has no use for the keys.
        private static func isTyping(in window: NSWindow) -> Bool {
            (window.firstResponder as? NSText)?.isEditable == true
        }
    }
}

/// The window that the page is in. Not always the key one: a sheet, or another app, may be in front of it.
@MainActor
final class PageWindow {
    fileprivate(set) weak var window: NSWindow?

    /// Ends typing in any text field, so that the keys go to the page.
    func takeKeys() { window?.makeFirstResponder(nil) }
}

extension Writer.Key {
    init?(_ event: NSEvent) {
        switch event.specialKey {
        case .leftArrow: self = .left
        case .rightArrow: self = .right
        case .upArrow: self = .up
        case .downArrow: self = .down
        case .tab, .backTab: self = .tab
        case .carriageReturn, .enter, .newline: self = .enter
        case .delete, .backspace, .deleteForward: self = .delete
        default:
            guard let letter = event.characters?.first, event.specialKey == nil else { return nil }
            self = letter == " " ? .space : letter == "\u{7F}" ? .delete : .letter(letter)
        }
    }
}
