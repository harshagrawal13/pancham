import AppKit
import SwiftUI

/// Hears the keys pressed in this window before anything else does, unless a text field has them. The page has no
/// focus of its own to lose, so Space always plays and a swara always lands on the caret.
struct KeyMonitor: NSViewRepresentable {
    /// Returns whether the key was used.
    let onKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.onKey = onKey }

    final class MonitorView: NSView {
        var onKey: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // A new window hands the keys to its first text field, the search. They belong to the page.
            DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      !(window.firstResponder is NSText),
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                      self.onKey?(event) == true else { return event }
                return nil
            }
        }
    }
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
