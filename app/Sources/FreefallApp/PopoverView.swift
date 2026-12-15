import FreefallClient
import FreefallCore
import SwiftUI

/// The popover: the switch, the Line, what it heard, where it acts, a request
/// field, and the brain. 320 pt wide; its window draws the surface.
struct PopoverView: View {
    static let width: CGFloat = 320

    @ObservedObject var state: AppState
    @ObservedObject var buddy: BuddyModel
    let field: RequestFieldFocus
    var open: (AppWindow) -> Void = { _ in }
    var close: () -> Void = {}
    /// The app menu is open because Background needs an app.
    @State private var pickingApp = false
    @State private var backgroundWaits = false

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.m) {
            header
            StateLine(model: buddy).frame(height: 24)
            lastRequest
            if let problem { notice(problem) }
            Hairline()
            cursor
            app
            liveVideo
            Hairline()
            RequestField(text: $state.draft, focus: field, send: send)
            Hairline()
            footer
        }
        .padding(Sky.Space.l)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func send() {
        let text = state.draft
        state.draft = ""
        state.ask(text)
    }

    private var header: some View {
        HStack {
            Text("OpenSkydive").font(Sky.strong).foregroundStyle(Sky.ink)
            Spacer()
            Toggle(state.isOn ? "ON" : "OFF", isOn: Binding(get: { state.isOn }, set: { $0 ? state.turnOn() : state.turnOff() }))
                .toggleStyle(.switch)
                .font(Sky.small).foregroundStyle(Sky.ink2)
                .tint(Sky.live)
                .accessibilityLabel("OpenSkydive")
                .help("\(state.isOn ? "Turn off" : "Turn on"), \(state.shortcut.text)")
        }
    }

    // MARK: - What happened

    @ViewBuilder private var lastRequest: some View {
        HStack(spacing: Sky.Space.s) {
            Text(status).font(Sky.body).foregroundStyle(Sky.ink).lineLimit(1).truncationMode(.middle).help(status)
            Spacer(minLength: 0)
            if buddy.pill == .idle || buddy.pill == .listening || isActing, let ms = state.request?.milliseconds {
                Text("\(ms) ms").font(Sky.data).foregroundStyle(Sky.ink2)
                    .help("From your request to the first finished action")
            }
        }
    }

    private var isActing: Bool { if case .acting = buddy.pill { return true } else { return false } }

    /// The state in words. The last request stays until something newer happens.
    private var status: String {
        switch buddy.pill {
        case .acting, .confirm, .stopped, .control, .preparing: return buddy.pill.text
        case .idle, .listening, .heard:
            if let r = state.request { return "\(r.spoken ? "Heard" : "Asked") “\(r.text)”" }
            return buddy.pill == .listening ? "Listening" : "Off. Click the switch or press \(state.shortcut.text)."
        }
    }

    private struct Problem { var text: String; var action: String; var run: () -> Void }

    /// The first thing that keeps OpenSkydive from working, with its fix.
    private var problem: Problem? {
        if case .unreachable(let why) = state.status { return Problem(text: why, action: "Try again") { state.connect() } }
        if let missing = state.missingKey { return Problem(text: missing, action: "Add key") { open(.settings) } }
        if let a = state.account, state.brainChoice == BrainCatalog.chatGPT, !a.signedIn {
            return Problem(text: a.installed ? "Sign in with ChatGPT to use your plan." : "ChatGPT needs the Codex tool.", action: "Set up") { open(.settings) }
        }
        if !state.permissions.granted.contains(.accessibility) {
            return Problem(text: "Without Accessibility, OpenSkydive clicks nothing.", action: "Allow") { state.permissions.allow(.accessibility) }
        }
        if !state.permissions.granted.contains(.screen) {
            return Problem(text: "Without Screen Recording, OpenSkydive sees nothing.", action: "Allow") { state.permissions.allow(.screen) }
        }
        if case .failed(let why) = state.voice.modelState {
            return Problem(text: "Voice model: \(why)", action: "Retry") { state.voice.prepareModels() }
        }
        if let note = state.brainNote { return Problem(text: note, action: "") {} }
        return nil
    }

    private func notice(_ p: Problem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Sky.Space.s) {
            Text(p.text).font(Sky.small).foregroundStyle(Sky.ink2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !p.action.isEmpty { Button(p.action, action: p.run).controlSize(.small) }
        }
        .onAppear { state.permissions.watch() }
        .onDisappear { state.permissions.unwatch() }
    }

    // MARK: - Where it acts

    private static let labelWidth: CGFloat = 52

    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Sky.Space.m) {
            Text(label).font(Sky.body).foregroundStyle(Sky.ink2).frame(width: Self.labelWidth, alignment: .leading).accessibilityHidden(true)
            content()
        }
    }

    private var cursor: some View {
        VStack(alignment: .leading, spacing: Sky.Space.xs) {
            row("Cursor") {
                Picker("Cursor", selection: Binding(get: { backgroundWaits ? .background : state.mode }, set: choose)) {
                    Text("Drive").tag(InputMode.drive)
                    Text("Background").tag(InputMode.background)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            row("") {
                Text(backgroundWaits ? "Choose an app to work in" : state.mode == .drive ? "Uses your pointer" : "Your pointer stays yours")
                    .font(Sky.small).foregroundStyle(Sky.ink2)
            }
        }
    }

    private func choose(_ mode: InputMode) {
        guard !state.choose(mode) else { return }
        backgroundWaits = true
        pickingApp = true
    }

    private var app: some View {
        row("App") {
            TargetAppPicker(selected: state.targetApp, opening: $pickingApp, choose: { app in
                state.choose(app: app, background: backgroundWaits)
                backgroundWaits = false
            }, dismissed: { backgroundWaits = false })
        }
    }

    private var liveVideo: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live video").font(Sky.body).foregroundStyle(Sky.ink)
                Text(state.liveStatus ?? state.liveProblem ?? "1 frame/s to Gemini").font(Sky.small).foregroundStyle(Sky.ink2)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if state.liveProblem == nil || state.liveVideo {
                Toggle("Live video", isOn: Binding(get: { state.liveVideo }, set: state.setLiveVideo))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Sky.live)
            } else {
                Button("Set up") { open(.settings) }.controlSize(.small)
            }
        }
    }

    // MARK: - Brain

    private var footer: some View {
        HStack(alignment: .bottom, spacing: Sky.Space.m) {
            if state.brainChoice == BrainCatalog.chatGPT {
                QuotaView(account: state.account)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.brainChoice.name).font(Sky.strong).foregroundStyle(Sky.ink)
                    Text(state.model(for: state.brainChoice)).font(Sky.small).foregroundStyle(Sky.ink2).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            Button("Settings…") { open(.settings) }.buttonStyle(Pressable()).font(Sky.small).foregroundStyle(Sky.live).fixedSize()
        }
    }
}
