import AppKit
import Carbon
import SkydriftClient
import SwiftUI

/// The one shortcut: a key with at least one modifier.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    /// The key alone, as it is shown ("Space", "K").
    var key: String
    var modifiers: UInt

    static let standard = Shortcut(keyCode: UInt32(kVK_Space), key: "Space", modifiers: NSEvent.ModifierFlags.control.rawValue)
    private static let order: [(NSEvent.ModifierFlags, String, Int)] = [
        (.control, "⌃", controlKey), (.option, "⌥", optionKey), (.shift, "⇧", shiftKey), (.command, "⌘", cmdKey),
    ]
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    init(keyCode: UInt32, key: String, modifiers: UInt) {
        self.keyCode = keyCode
        self.key = key
        self.modifiers = modifiers
    }

    /// Nil without ⌃, ⌥ or ⌘: the key alone must keep working in every app.
    init?(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection([.control, .option, .shift, .command])
        guard !flags.isDisjoint(with: [.control, .option, .command]),
              let key = Self.names[Int(e.keyCode)] ?? e.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return nil }
        self.init(keyCode: UInt32(e.keyCode), key: key, modifiers: flags.rawValue)
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
    /// "⌃Space".
    var text: String { Self.order.filter { flags.contains($0.0) }.map(\.1).joined() + key }
    var carbonModifiers: UInt32 { UInt32(Self.order.filter { flags.contains($0.0) }.reduce(0) { $0 | $1.2 }) }
    /// For showing it in a menu; empty when a menu cannot show the key.
    var menuKey: String { key == "Space" ? " " : key.count == 1 ? key.lowercased() : "" }
}

/// Global hotkey with press and release, via Carbon: no permission needed.
final class Hotkey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let down: () -> Void
    private let up: () -> Void

    /// Nil when macOS or another app holds the shortcut.
    init?(_ shortcut: Shortcut, down: @escaping () -> Void, up: @escaping () -> Void) {
        self.down = down
        self.up = up
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return noErr }
            let hotkey = Unmanaged<Hotkey>.fromOpaque(data).takeUnretainedValue()
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { hotkey.down() } else { hotkey.up() }
            return noErr
        }, 2, &types, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x4646_4C4C), id: 1)
        guard RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Click, then press the new shortcut. Esc keeps the old one.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    @State private var monitor: Any?

    var body: some View {
        Button(monitor == nil ? shortcut.text : "Press the new shortcut") { monitor == nil ? record() : stop() }
            .accessibilityLabel("Shortcut, \(shortcut.text)")
            .onDisappear(perform: stop)
    }

    private func record() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if Int(e.keyCode) == kVK_Escape {
                stop()
            } else if let new = Shortcut(e) {
                shortcut = new
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
