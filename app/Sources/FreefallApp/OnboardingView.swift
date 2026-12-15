import FreefallClient
import FreefallCore
import SwiftUI

/// Three screens: permissions, a brain, a first try. Nothing here blocks:
/// Continue always works and closing the window keeps the progress.
struct OnboardingView: View {
    static let size = CGSize(width: 480, height: 400)
    private static let steps = 3

    @ObservedObject var state: AppState
    let finish: () -> Void

    private var step: Int { min(max(0, state.onboardingStep), Self.steps - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.l) {
            StopsLine(step: step, count: Self.steps)
            Group {
                switch step {
                case 0: PermissionsStep(permissions: state.permissions)
                case 1: BrainStep(state: state)
                default: TryStep(state: state, buddy: state.overlay.model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if step > 0 { VoiceModelView(voice: state.voice) }
            buttons
        }
        .padding(Sky.Space.xl)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Sky.panel)
        .onAppear(perform: entered)
        .onChange(of: step) { _, _ in entered() }
    }

    private var buttons: some View {
        HStack {
            Button("Back") { state.onboardingStep = step - 1 }.disabled(step == 0)
            Spacer()
            if step < Self.steps - 1 {
                Button(step == 0 && !state.permissions.granted.contains(.microphone) ? "Continue without Microphone" : "Continue") {
                    state.onboardingStep = step + 1
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Finish") {
                    state.onboarded = true
                    state.onboardingStep = 0
                    finish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    /// From the second screen on: the brain answers the sign-in check, and the
    /// voice model downloads in the background.
    private func entered() {
        guard step > 0 else { return }
        state.prepareVoice()
        if state.status == .connected { state.refreshAccount() } else if state.status == .off { state.connect() }
    }
}

/// The Line across the top with one stop per screen.
private struct StopsLine: View {
    let step: Int
    let count: Int

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2, dot: CGFloat = 7
            func x(_ i: Int) -> CGFloat { dot / 2 + (size.width - dot) * CGFloat(i) / CGFloat(count - 1) }
            func line(to end: CGFloat, _ color: Color) {
                context.stroke(Path { $0.move(to: CGPoint(x: dot / 2, y: y)); $0.addLine(to: CGPoint(x: end, y: y)) }, with: .color(color), lineWidth: Sky.lineWidth)
            }
            line(to: x(count - 1), Sky.ink2.opacity(0.35))
            line(to: x(step), Sky.live)
            for i in 0..<count {
                let circle = Path(ellipseIn: CGRect(x: x(i) - dot / 2, y: y - dot / 2, width: dot, height: dot))
                context.fill(circle, with: .color(i <= step ? Sky.live : Sky.panel))
                if i > step { context.stroke(circle, with: .color(Sky.ink2), lineWidth: 1) }
            }
        }
        .frame(height: Sky.Space.m)
        .accessibilityElement()
        .accessibilityLabel("Step \(step + 1) of \(count)")
    }
}

private struct PermissionsStep: View {
    @ObservedObject var permissions: PermissionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.m) {
            Text("Let OpenSkydive see and click.").font(Sky.title).foregroundStyle(Sky.ink)
            VStack(spacing: Sky.Space.s) {
                ForEach(PermissionsModel.Kind.allCases) { kind in
                    PermissionRow(kind: kind, permissions: permissions)
                    if kind != PermissionsModel.Kind.allCases.last { Hairline() }
                }
            }
            Text("OpenSkydive starts in Drive, which uses your pointer. Move the mouse at any time to take over.")
                .font(Sky.small).foregroundStyle(Sky.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { permissions.watch() }
        .onDisappear { permissions.unwatch() }
    }
}

private struct BrainStep: View {
    @ObservedObject var state: AppState

    private var usesChatGPT: Bool { state.brainChoice == BrainCatalog.chatGPT }

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.m) {
            Text("Choose a brain.").font(Sky.title).foregroundStyle(Sky.ink)
            HStack(spacing: Sky.Space.m) {
                ChoiceCard(title: "ChatGPT Plus", text: "Sign in with the plan you already pay for", selected: usesChatGPT) {
                    state.select(brain: BrainCatalog.chatGPT)
                }
                ChoiceCard(title: "Gemini, API key, or local", text: "Free tier, your own key, or Ollama on this Mac", selected: !usesChatGPT) {
                    if usesChatGPT { state.select(brain: BrainCatalog.choice(id: "gemini")) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if usesChatGPT {
                ChatGPTSetup(state: state)
            } else {
                Picker("Service", selection: Binding(get: { state.brainID }, set: { state.select(brain: BrainCatalog.choice(id: $0)) })) {
                    ForEach(BrainCatalog.others) { Text($0.name).tag($0.id) }
                }
                BrainSetup(state: state, brain: state.brainChoice)
            }
        }
    }
}

private struct ChoiceCard: View {
    let title: String
    let text: String
    let selected: Bool
    let choose: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: Sky.Space.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(Sky.strong).foregroundStyle(Sky.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark").font(Sky.strong).foregroundStyle(Sky.live).opacity(selected ? 1 : 0)
                }
                Text(text).font(Sky.small).foregroundStyle(Sky.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(Sky.Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay {
                RoundedRectangle(cornerRadius: Sky.Radius.panel)
                    .strokeBorder(selected ? Sky.live : Sky.hairline(increasedContrast: contrast == .increased), lineWidth: selected ? Sky.lineWidth : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .animation(reduceMotion ? nil : Sky.Motion.control, value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TryStep: View {
    @ObservedObject var state: AppState
    @ObservedObject var buddy: BuddyModel
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.m) {
            HStack {
                Text("Say “scroll down”.").font(Sky.title).foregroundStyle(Sky.ink)
                Spacer()
                Toggle(state.isOn ? "ON" : "OFF", isOn: Binding(get: { state.isOn }, set: { $0 ? state.turnOn() : state.turnOff() }))
                    .toggleStyle(.switch).font(Sky.small).foregroundStyle(Sky.ink2).tint(Sky.live).accessibilityLabel("OpenSkydive")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Sky.Space.s) {
                    ForEach(Self.sample, id: \.self) { line in
                        Text(line).font(Sky.body).foregroundStyle(Sky.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Sky.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay { RoundedRectangle(cornerRadius: Sky.Radius.control).strokeBorder(Sky.hairline(increasedContrast: false)) }
            RequestField(text: $text, prompt: "Or type it here", send: {
                let request = text
                text = ""
                state.ask(request)
            })
            Text(note).font(Sky.small).foregroundStyle(Sky.ink2).lineLimit(2)
        }
    }

    private var note: String {
        if let missing = state.missingKey { return missing + " Go back to add it." }
        if case .unreachable(let why) = state.status { return why }
        if !state.permissions.granted.contains(.accessibility) { return "Without Accessibility, OpenSkydive says what it would do and does nothing." }
        return "Keep the pointer over the text. Press Esc twice to stop everything."
    }

    private static let sample = [
        "This text scrolls, so you can see OpenSkydive work.",
        "Talk the way you would to a person sitting next to you. Short requests are the fastest.",
        "“Open the second result.” “Type hello.” “What does this button do?”",
        "The pill at the top of your screen shows what OpenSkydive is doing. Click it to turn OpenSkydive on or off, and drag it wherever you like.",
        "When a step sends, buys, or deletes something, the pill asks first. Only a click approves it.",
        "Move the mouse or type while it works, and you have control again.",
        "Press Esc twice to stop everything: the action, the keys it holds, and the microphone.",
        "You reached the end. Click Finish when you are ready.",
    ]
}
