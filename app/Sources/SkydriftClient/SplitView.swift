import AppKit
import ApplicationServices
import Foundation

/// The split view of a browser that has one (Dia, Arc), opened from its own menu.
/// The browser then shows an empty field for the address of the new pane.
final class SplitView {
    /// Longest wait for that field, seconds.
    static let fieldWait = 2.5
    private var before: AXNode?

    /// "Open Split Pane" in Dia, "Add Split View" in Arc. Never an item that closes or moves one.
    static func opensSplit(title: String) -> Bool {
        title.range(of: #"^(open|add|new)\b.*\bsplit\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Nil when the app has no such menu item.
    func open(pid: pid_t) -> Bool? {
        let app = AXNode.application(pid: pid)
        before = app.focused
        for menu in app.node(kAXMenuBarAttribute)?.children ?? [] where menu.string(kAXTitleAttribute) != "Apple" {
            for item in menu.children.flatMap(\.children) where Self.opensSplit(title: item.string(kAXTitleAttribute) ?? "") {
                // Dia reports this item as grayed out until its menu was opened, and runs it anyway.
                return item.perform(kAXPressAction) == .success
            }
        }
        return nil
    }

    /// True once the keys go to an empty text field that did not have them before.
    func ready(pid: pid_t) -> Bool {
        guard let now = AXNode.application(pid: pid).focused, before.map({ !CFEqual($0.element, now.element) }) ?? true else { return false }
        guard AXNode.textRoles.contains(now.role) else { return false }
        return AXSearch.focusedField(pid: pid)?.empty == true
    }
}
