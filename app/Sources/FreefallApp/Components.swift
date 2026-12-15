import AppKit
import FreefallClient
import SwiftUI

/// The Line as the pill shows it now.
struct StateLine: View {
    @ObservedObject var model: BuddyModel
    var body: some View { SkyLine(model.pill.line(), color: model.pill.lineColor, levels: { [model] in model.levels }) }
}

/// Twenty ticks on the Line, filled up to what is left of the allowance.
struct QuotaGauge: View {
    /// Nil draws empty ticks.
    let quota: ChatGPTAccount.Quota?

    var body: some View {
        Canvas { context, size in
            let ticks = ChatGPTAccount.Quota.ticks, filled = quota?.filled ?? 0
            let middle = size.height / 2
            func line(_ from: CGPoint, _ to: CGPoint, _ color: Color) {
                context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(color), lineWidth: Sky.lineWidth)
            }
            let step = (size.width - Sky.lineWidth) / CGFloat(ticks - 1)
            func x(_ i: Int) -> CGFloat { CGFloat(i) * step + Sky.lineWidth / 2 }
            line(CGPoint(x: 0, y: middle), CGPoint(x: size.width, y: middle), Sky.ink2.opacity(0.35))
            if filled > 0 { line(CGPoint(x: 0, y: middle), CGPoint(x: x(filled - 1), y: middle), color) }
            for i in 0..<ticks {
                let reach: CGFloat = i.isMultiple(of: 5) || i == ticks - 1 ? 5 : 3
                line(CGPoint(x: x(i), y: middle - reach), CGPoint(x: x(i), y: middle + reach), i < filled ? color : Sky.ink2.opacity(0.5))
            }
        }
        .frame(height: 12)
        .accessibilityElement()
        .accessibilityLabel(quota.map { "\($0.percent) of your allowance left" } ?? "Quota unavailable")
    }

    private var color: Color {
        switch quota?.level {
        case .critical: return Sky.stop
        case .low: return Sky.decide
        default: return Sky.live
        }
    }
}

/// The ChatGPT allowance with its reset time, or "Quota unavailable".
struct QuotaView: View {
    let account: ChatGPTAccount?
    var name = true

    var body: some View {
        let quota = account?.quota
        VStack(alignment: .leading, spacing: Sky.Space.xs) {
            HStack(spacing: Sky.Space.m) {
                if name { Text(account?.name ?? BrainCatalog.chatGPT.name).font(Sky.strong).foregroundStyle(Sky.ink).fixedSize() }
                QuotaGauge(quota: quota)
                if let quota { Text(quota.percent).font(Sky.data).foregroundStyle(Sky.ink) }
            }
            if quota == nil {
                Text("Quota unavailable").font(Sky.small).foregroundStyle(Sky.ink2)
            } else if let reset = quota?.resetText() {
                Text(reset).font(Sky.data).foregroundStyle(Sky.ink2)
            }
        }
    }
}

/// A key for the Keychain. A saved key is never shown again.
struct KeyField: View {
    @ObservedObject var state: AppState
    let account: String
    let hint: String
    @State private var value = ""
    @State private var failed = false

    private var key: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.xs) {
            HStack(spacing: Sky.Space.s) {
                if state.savedKeys.contains(account) {
                    Label("Saved in Keychain", systemImage: "checkmark").font(Sky.body).foregroundStyle(Sky.live)
                    Spacer(minLength: 0)
                    Button("Remove", role: .destructive) { state.removeKey(account: account) }
                } else {
                    SecureField("API key", text: $value, prompt: Text("API key")).labelsHidden().textFieldStyle(.roundedBorder).onSubmit(save)
                    Button("Save", action: save).disabled(key.isEmpty)
                }
            }
            Text(failed ? "macOS did not save the key. Unlock your login keychain and try again." : hint)
                .font(Sky.small).foregroundStyle(failed ? Sky.stop : Sky.ink2)
        }
        .onChange(of: account) { _, _ in
            value = ""
            failed = false
        }
    }

    private func save() {
        guard !key.isEmpty else { return }
        failed = !state.save(key: key, account: account)
        if !failed { value = "" }
    }
}

/// Copies `text`, and says so for a moment.
struct CopyButton: View {
    let text: String
    var title = "Copy"
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : title) {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(text, forType: .string)
        }
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = false
        }
    }
}

/// A command to run in Terminal, with a copy button.
struct CommandRow: View {
    let command: String
    var body: some View {
        HStack(spacing: Sky.Space.s) {
            Text(command).font(Sky.small.monospaced()).foregroundStyle(Sky.ink).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            CopyButton(text: command)
        }
    }
}

/// The voice model's download, or why it stopped. Empty once it is ready.
struct VoiceModelView: View {
    @ObservedObject var voice: ParakeetVoiceEngine

    var body: some View {
        switch voice.modelState {
        case .idle, .ready: EmptyView()
        case .downloading(let p):
            HStack(spacing: Sky.Space.m) {
                Text("Voice model").font(Sky.small).foregroundStyle(Sky.ink2)
                SkyLine(.progress(p), color: Sky.live).frame(height: Sky.Space.m)
                Text(AppState.downloadText(p, version: voice.version) ?? "Preparing").font(Sky.data).foregroundStyle(Sky.ink2)
            }
            .accessibilityElement(children: .combine)
        case .failed(let why):
            HStack(spacing: Sky.Space.m) {
                Text("Voice model: \(why)").font(Sky.small).foregroundStyle(Sky.stop).lineLimit(1).help(why)
                Spacer(minLength: 0)
                Button("Retry") { voice.prepareModels() }
            }
        }
    }
}

/// The ChatGPT account: install, sign in, or what is left of the plan.
struct ChatGPTSetup: View {
    @ObservedObject var state: AppState
    static let install = "npm i -g @openai/codex"

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.s) {
            if let account = state.account {
                if !account.installed {
                    Text("ChatGPT sign-in uses OpenAI's Codex tool. Run this in Terminal, then check again.")
                        .font(Sky.small).foregroundStyle(Sky.ink2).fixedSize(horizontal: false, vertical: true)
                    CommandRow(command: Self.install)
                    Button("Check again") { state.refreshAccount() }
                } else if account.signedIn {
                    QuotaView(account: account)
                } else {
                    HStack(spacing: Sky.Space.s) {
                        Button(state.signingIn ? "Waiting for your browser" : "Sign in with ChatGPT") { state.signIn() }
                            .disabled(state.signingIn)
                        if state.signingIn { Button("Open again") { state.signIn() } }
                    }
                }
                if let problem = state.signInError ?? (account.installed ? account.error : nil) {
                    Text(problem).font(Sky.small).foregroundStyle(Sky.stop).fixedSize(horizontal: false, vertical: true)
                }
            } else if case .unreachable(let why) = state.status {
                Text(why).font(Sky.small).foregroundStyle(Sky.stop).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { state.connect() }
            } else {
                Text(state.status == .connected ? "Checking your ChatGPT sign-in" : "Starting the brain").font(Sky.small).foregroundStyle(Sky.ink2)
            }
        }
    }
}

/// Key, Ollama model or note for a brain that is not ChatGPT.
struct BrainSetup: View {
    @ObservedObject var state: AppState
    let brain: BrainChoice

    var body: some View {
        Group {
            if let account = brain.keyAccount {
                KeyField(state: state, account: account, hint: brain.hint)
            } else if brain.id == "ollama" {
                ollama
            } else {
                Text("Plans with a fixed script. It clicks nothing.").font(Sky.small).foregroundStyle(Sky.ink2)
            }
        }
        .onAppear { if brain.id == "ollama" { state.detectOllama() } }
        .onChange(of: brain) { _, new in if new.id == "ollama" { state.detectOllama() } }
    }

    @ViewBuilder private var ollama: some View {
        if let models = state.ollamaModels, !models.isEmpty {
            Picker("Model", selection: Binding(get: { state.model(for: brain) }, set: { state.pick(model: $0, for: brain) })) {
                ForEach(models, id: \.self) { Text($0).tag($0) }
            }
            .accessibilityHint("Choose a model that reads images")
            if !models.contains(where: BrainCatalog.readsImages) {
                Text("OpenSkydive needs a model that reads images. Run: ollama pull \(brain.defaultModel)")
                    .font(Sky.small).foregroundStyle(Sky.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: Sky.Space.s) {
                Text(state.ollamaModels == nil ? "Ollama is not running. Open it, then check again."
                     : "Ollama has no models yet. Run: ollama pull \(brain.defaultModel)")
                    .font(Sky.small).foregroundStyle(Sky.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Check again") { state.detectOllama() }
            }
        }
    }
}
