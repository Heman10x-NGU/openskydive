import AppKit
import FreefallClient
import SwiftUI

/// Lets the popover give the field the keyboard.
@MainActor
final class RequestFieldFocus {
    weak var view: NSTextView?
    func take() {
        guard let view else { return }
        view.window?.makeFirstResponder(view)
    }
}

/// A text box that grows from one to four lines, then scrolls. Return sends,
/// Shift-Return adds a line.
struct RequestField: View {
    @Binding var text: String
    var prompt = "Type a request or a correction"
    var focus: RequestFieldFocus?
    let send: () -> Void
    @State private var height = RequestEditor.height(lines: 1)
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .bottom, spacing: Sky.Space.s) {
            RequestEditor(text: $text, height: $height, focus: focus, label: prompt, send: send)
                .frame(height: height)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(prompt).font(Sky.body).foregroundStyle(Sky.ink2).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            Button(action: send) {
                Image(systemName: "return").font(Sky.small).foregroundStyle(text.isEmpty ? Sky.ink2 : Sky.live)
                    .frame(height: RequestEditor.height(lines: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Pressable())
            .disabled(text.isEmpty)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, Sky.Space.s)
        .padding(.vertical, Sky.Space.xs + 2)
        .overlay { RoundedRectangle(cornerRadius: Sky.Radius.control).strokeBorder(Sky.hairline(increasedContrast: contrast == .increased)) }
    }
}

private struct RequestEditor: NSViewRepresentable {
    static let maxLines = 4
    static let font = NSFont.systemFont(ofSize: 13)

    static func height(lines: Int) -> CGFloat { (NSLayoutManager().defaultLineHeight(for: font) * CGFloat(lines)).rounded(.up) }

    @Binding var text: String
    @Binding var height: CGFloat
    let focus: RequestFieldFocus?
    let label: String
    let send: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.font = Self.font
        view.textColor = NSColor(Sky.ink)
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        focus?.view = view
        if view.string != text, !view.hasMarkedText() { view.string = text }
        context.coordinator.measure(view)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RequestEditor
        init(_ parent: RequestEditor) { self.parent = parent }

        func textDidChange(_ n: Notification) {
            guard let view = n.object as? NSTextView else { return }
            parent.text = view.string
            measure(view)
        }

        /// Not called while an input method composes, so Return confirms there.
        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                view.insertNewlineIgnoringFieldEditor(nil)
            } else {
                parent.send()
            }
            return true
        }

        func measure(_ view: NSTextView) {
            guard let layout = view.layoutManager, let container = view.textContainer else { return }
            layout.ensureLayout(for: container)
            let needed = layout.usedRect(for: container).height.rounded(.up)
            let next = min(RequestEditor.height(lines: RequestEditor.maxLines), max(RequestEditor.height(lines: 1), needed))
            guard abs(next - parent.height) > 0.5 else { return }
            let parent = parent
            DispatchQueue.main.async { parent.height = next }  // never during a view update
        }
    }
}
