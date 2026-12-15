import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// `FreefallApp --shot NAME`: render one surface with sample data, so the
/// design can be checked. No brain, no microphone, no prompts, and nothing is
/// saved: the settings live in a throwaway domain and history in memory.
///
/// NAME: popover, onboarding, onboarding-model, onboarding-try,
/// onboarding-sayhi, settings, history, pill, callouts.
@MainActor
enum Shots {
    private static var keep: [AnyObject] = []
    private static let domain = "dev.openskydive.shots"

    static func run(name: String, argv: [String]) {
        func option(_ flag: String) -> String? { argv.firstIndex(of: flag).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil } }
        let app = NSApplication.shared
        if let theme = option("--theme") { app.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua) }
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let state = AppState(defaults: defaults, history: nil)
        fill(state)
        let w = window(name, state)
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.center()
        w.orderFrontRegardless()
        keep = [w, state]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            // Window id for `screencapture -l` (captures only this window).
            if let path = option("--frame-file") { try? String(w.windowNumber).write(toFile: path, atomically: true, encoding: .utf8) }
            print("window \(w.windowNumber)")
            if let path = option("--png") {
                png(w, to: path)
                exit(0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        app.run()
    }

    /// Draws the window without screen capture, so no permission is needed.
    private static func png(_ w: NSWindow, to path: String) {
        guard let view = w.contentView?.superview ?? w.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func window(_ name: String, _ state: AppState) -> NSWindow {
        switch name {
        case "popover":
            return bare(PopoverView(state: state, buddy: state.overlay.model, field: RequestFieldFocus()).skySurface())
        case "pill": return bare(BuddySheetView())
        case "callouts":
            return bare(VStack(spacing: Sky.Space.l) { ForEach(OverlayColor.allCases) { CalloutSample(color: $0) } }
                .padding(Sky.Space.xl).background(Sky.panel))
        case "onboarding-model": state.onboardingStep = 1
        case "onboarding-sayhi":
            state.brainID = "deepseek"
            state.onboardingStep = 1
        case "onboarding-try": state.onboardingStep = 2
        default: break
        }
        let kind = AppWindow(rawValue: name.hasPrefix("onboarding") ? "onboarding" : name) ?? .settings
        return kind.make(state: state, open: { _ in }, close: {})
    }

    private static func bare(_ view: some View) -> NSWindow {
        let host = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.contentView = host
        return w
    }

    private static func fill(_ s: AppState) {
        s.status = .connected
        s.account = ChatGPTAccount(installed: true, signedIn: true, plan: "plus", models: ["gpt-6.3-astra"],
                                   quota: .init(left: 0.64, resets: Date().addingTimeInterval(5400)))
        s.request = .init(text: "open the second result", spoken: true, start: 0, milliseconds: 212)
        s.savedKeys = [AppState.liveKey]
        (s.live, s.liveVideo, s.liveStatus) = (true, true, "1 frame/s to Gemini")
        s.overlay.model.micOn = true
        for i in 0..<24 { s.overlay.model.setMicLevel(0.35 + 0.3 * sin(Double(i) * 0.9)) }
        let now = Date()
        func step(_ id: String, _ line: String, _ text: String, _ c: [Double], ok: Bool = true) -> Step {
            Step(id: id, line: line, text: text, status: ok ? .done : .failed, ok: ok, see: c[0], send: c[1], think: c[2], act: c[3], app: c[4], check: c[5])
        }
        s.tasks = [
            TaskRecord(id: "2", title: "Search for Jev", state: "done", started: now.addingTimeInterval(-600), ended: now.addingTimeInterval(-597), mode: "drive",
                       notes: ["Typed Jev in Directory and pressed Search. One result."],
                       steps: [step("a1", "click 712 116", "Clicked", [90, 40, 610, 12, 180, 100]),
                               step("a2", "type \"Jev\"", "Typed \"Jev\"", [80, 40, 430, 9, 120, 80]),
                               step("a3", "click 852 116", "Clicked", [90, 40, 410, 11, 120, 100], ok: false)]),
            TaskRecord(id: "1", title: "Rename the Q4 deck in Finder", state: "stopped", started: now.addingTimeInterval(-90_000),
                       ended: now.addingTimeInterval(-89_986), mode: "background"),
        ]
    }
}
