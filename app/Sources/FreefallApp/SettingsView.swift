import FreefallClient
import FreefallCore
import SwiftUI

/// Every control here changes something real, at once.
struct SettingsView: View {
    @ObservedObject var state: AppState
    var openHistory: () -> Void = {}
    @State private var confirmsReset = false
    @State private var model = ""
    @State private var server = ""
    @State private var brainURL = ""
    @State private var mcpCommand = BrainLaunch.mcpCommand(install: nil)

    private static let decisionDocs = URL(string: "https://github.com/Heman10x-NGU/openskydive/blob/main/docs/decision-models.md")!

    var body: some View {
        VStack(spacing: 0) {
            StateLine(model: state.overlay.model)
                .frame(height: Sky.Space.l)
                .padding(.horizontal, Sky.Space.xl)
            Form {
                activation
                brain
                agent
                overlay
                decisions
                permissions
                advanced
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .font(Sky.body)
        .tint(Sky.live)
        .frame(width: 480, height: 600)
        .background(Sky.panel)
        .onAppear {
            load()
            state.permissions.watch()
            state.refreshAccount()
        }
        .onDisappear { state.permissions.unwatch() }
        .onChange(of: state.brainID) { _, _ in load() }
    }

    private func load() {
        model = state.model(for: state.brainChoice)
        server = state.deciderServer
        brainURL = state.brainURL
        mcpCommand = BrainLaunch.mcpCommand(install: BrainProcess.readInstall())
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(Sky.small).foregroundStyle(Sky.ink2).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Sections

    private var activation: some View {
        Section("Activation") {
            Picker("Style", selection: $state.activation) {
                Text("Hands-free").tag(ParakeetVoiceEngine.Mode.handsFree)
                Text("Hold to talk").tag(ParakeetVoiceEngine.Mode.holdToTalk)
            }
            .pickerStyle(.segmented)
            caption(state.activation == .handsFree ? "Tap once and just talk. Tap again to turn it off." : "Hold the shortcut while you talk. Best in noisy rooms.")
            LabeledContent("Shortcut") { ShortcutRecorder(shortcut: $state.shortcut) }
            if state.shortcutTaken { Text("Another app uses this shortcut. Choose a different one.").font(Sky.small).foregroundStyle(Sky.stop) }
            Picker("Speech model", selection: $state.voiceModelVersion) {
                Text("English (v2)").tag(VoiceModelVersion.v2)
                Text("Multilingual (v3)").tag(VoiceModelVersion.v3)
            }
            .pickerStyle(.segmented)
            caption(state.voiceModelVersion == .v2 ? "English only, and the smaller download." : "Understands 25 European languages.")
            VoiceModelView(voice: state.voice)
        }
    }

    private var brain: some View {
        Section("Brain") {
            Picker("Service", selection: Binding(get: { state.brainID }, set: { state.select(brain: BrainCatalog.choice(id: $0)) })) {
                ForEach(BrainCatalog.all) { Text($0.name).tag($0.id) }
            }
            if state.brainChoice == BrainCatalog.chatGPT {
                ChatGPTSetup(state: state)
                if let models = state.account?.models, !models.isEmpty {
                    Picker("Model", selection: Binding(get: { state.model(for: state.brainChoice) }, set: { state.pick(model: $0, for: state.brainChoice) })) {
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }
                }
            } else {
                if state.brainChoice.id != "ollama", !state.brainChoice.scripted {
                    TextField("Model", text: $model, prompt: Text(state.brainChoice.defaultModel))
                        .onSubmit { state.pick(model: model, for: state.brainChoice) }
                }
                BrainSetup(state: state, brain: state.brainChoice)
            }
            if state.brainID != "gemini" {
                LabeledContent("Live video key") { KeyField(state: state, account: AppState.liveKey, hint: "Gemini has a free tier: aistudio.google.com/apikey") }
            }
            LabeledContent("Claude Pro or Max") { CopyButton(text: mcpCommand, title: "Copy command") }
                .help(mcpCommand)
            caption("Lets Claude Code use OpenSkydive. Run it in Terminal.")
        }
    }

    private var agent: some View {
        Section("How it works for you") {
            Picker("Mouse speed", selection: $state.mouseSpeed) {
                Text("Fast").tag(MouseSpeed.fast)
                Text("Slow").tag(MouseSpeed.slow)
            }
            .pickerStyle(.segmented)
            caption(state.mouseSpeed == .fast ? "In Drive, the pointer jumps straight to its target." : "In Drive, the pointer glides, so you can follow it.")
            VStack(alignment: .leading, spacing: Sky.Space.xs) {
                Text("Custom instructions")
                TextEditor(text: $state.instructions)
                    .font(Sky.body)
                    .scrollContentBackground(.hidden)
                    .frame(height: 72)
                    .accessibilityLabel("Custom instructions")
                HStack {
                    caption("Sent with each request, for example “Answer in German”.")
                    Spacer()
                    Text("\(state.instructions.count) / \(AppState.instructionLimit)").font(Sky.data).foregroundStyle(Sky.ink2)
                }
            }
            LabeledContent("Memory") {
                HStack(spacing: Sky.Space.s) {
                    Button("History…", action: openHistory)
                    Button("Reset Memory", role: .destructive) { confirmsReset = true }
                }
            }
            .confirmationDialog("Reset memory?", isPresented: $confirmsReset) {
                Button("Reset Memory", role: .destructive) { state.resetMemory() }
            } message: {
                Text("This deletes your task history and starts a fresh session. You cannot undo it.")
            }
        }
    }

    private var overlay: some View {
        Section("Overlay color") {
            HStack(spacing: Sky.Space.m) {
                ForEach(OverlayColor.allCases) { color in
                    Swatch(color: color, selected: state.overlayColor == color) { state.overlayColor = color }
                }
                Spacer()
                Text(state.overlayColor.name).foregroundStyle(Sky.ink2)
            }
            CalloutSample(color: state.overlayColor)
        }
    }

    private var decisions: some View {
        Section("Decision model") {
            Picker("Safety checks", selection: Binding(get: { state.decider }, set: {
                state.decider = $0
                state.restartBrain()
            })) {
                ForEach(DecisionModel.allCases) { Text($0.name).tag($0) }
            }
            if state.decider == .server {
                TextField("Address", text: $server, prompt: Text(DecisionModel.defaultServer)).onSubmit {
                    guard let url = DecisionModel.serverURL(server) else { return }
                    state.deciderServer = url
                    state.restartBrain()
                }
                if DecisionModel.serverURL(server) == nil { Text("Enter an address such as \(DecisionModel.defaultServer)").font(Sky.small).foregroundStyle(Sky.stop) }
            }
            if let account = state.decider.keyAccount {
                KeyField(state: state, account: account, hint: "Without a key, OpenSkydive uses the built-in rules.")
            }
            HStack {
                caption("Decides which steps need your approval.")
                Spacer()
                Link("Compare models", destination: Self.decisionDocs).font(Sky.small)
            }
        }
    }

    private var permissions: some View {
        Section("Permissions") {
            ForEach(PermissionsModel.Kind.allCases) { PermissionRow(kind: $0, permissions: state.permissions) }
        }
    }

    private var advanced: some View {
        Section("Advanced") {
            TextField("Brain address", text: $brainURL, prompt: Text(Freefall.defaultBrainURL)).onSubmit {
                let url = brainURL.trimmingCharacters(in: .whitespacesAndNewlines)
                state.brainURL = url.isEmpty ? Freefall.defaultBrainURL : url
                brainURL = state.brainURL
                state.restartBrain()
            }
            Toggle("Start the brain with OpenSkydive", isOn: $state.autoStartBrain)
            if let note = state.brainNote { caption(note) }
        }
    }
}

private struct Swatch: View {
    let color: OverlayColor
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            Circle().fill(color.color)
                .overlay { Circle().strokeBorder(Sky.ink2, lineWidth: 1) }
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay { if selected { Circle().strokeBorder(Sky.ink, lineWidth: Sky.lineWidth) } }
                .contentShape(Circle())
        }
        .buttonStyle(Pressable())
        .help(color.name)
        .accessibilityLabel(color.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
