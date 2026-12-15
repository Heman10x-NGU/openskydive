import AppKit
import FreefallClient
import SwiftUI

/// "Whole screen" or one running app, with app icons. A native pop-up button,
/// because it must be possible to open its menu from code.
struct TargetAppPicker: NSViewRepresentable {
    let selected: String?
    /// Set to true to open the menu; back to false once it is open.
    @Binding var opening: Bool
    let choose: (String?) -> Void
    /// The menu opened by `opening` closed without a choice.
    let dismissed: () -> Void

    static let wholeScreen = "Whole screen"

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11)
        button.alphaValue = 0.85  // as quiet as its neighbors
        (button.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        button.target = context.coordinator
        button.action = #selector(Coordinator.picked(_:))
        button.setAccessibilityLabel("App")
        button.menu?.delegate = context.coordinator
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.fill(button.menu)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        let c = context.coordinator
        c.parent = self
        if button.selectedItem?.representedObject as? String != selected || button.selectedItem == nil { c.fill(button.menu) }
        c.select(in: button)
        guard opening, !c.isOpening else { return }
        c.isOpening = true
        DispatchQueue.main.async { c.open(button) }
    }

    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        var parent: TargetAppPicker
        var isOpening = false
        private var chosen = false
        init(_ parent: TargetAppPicker) { self.parent = parent }

        /// Apps come and go: list them again each time the menu opens.
        func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

        func fill(_ menu: NSMenu?) {
            guard let menu else { return }
            let own = ProcessInfo.processInfo.processIdentifier
            let apps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.processIdentifier != own && $0.localizedName != nil }
                .sorted { $0.localizedName!.localizedCaseInsensitiveCompare($1.localizedName!) == .orderedAscending }
            menu.removeAllItems()
            menu.addItem(item(TargetAppPicker.wholeScreen, app: nil, icon: NSImage(systemSymbolName: "display", accessibilityDescription: nil)))
            menu.addItem(.separator())
            apps.forEach { menu.addItem(item($0.localizedName!, app: $0.localizedName, icon: $0.icon)) }
            if let selected = parent.selected, !apps.contains(where: { $0.localizedName == selected }) {
                menu.addItem(item("\(selected) (not open)", app: selected, icon: nil))
            }
            menu.items.forEach { $0.state = !$0.isSeparatorItem && $0.representedObject as? String == parent.selected ? .on : .off }
        }

        private func item(_ title: String, app: String?, icon: NSImage?) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = app
            let icon = icon?.copy() as? NSImage
            icon?.size = NSSize(width: 14, height: 14)
            item.image = icon
            return item
        }

        func select(in button: NSPopUpButton) {
            let index = button.itemArray.firstIndex { !$0.isSeparatorItem && $0.representedObject as? String == parent.selected }
            button.selectItem(at: index ?? 0)
        }

        func open(_ button: NSPopUpButton) {
            chosen = false
            parent.opening = false
            button.performClick(nil)  // returns when the menu closes
            DispatchQueue.main.async { [self] in
                isOpening = false
                if !chosen { parent.dismissed() }
            }
        }

        @objc func picked(_ button: NSPopUpButton) {
            chosen = true
            parent.choose(button.selectedItem?.representedObject as? String)
        }
    }
}
