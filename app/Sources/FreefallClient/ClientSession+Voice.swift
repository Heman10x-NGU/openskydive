import AppKit
import Foundation
import FreefallCore

/// Connects the on-device voice engine to a session: speaking interrupts what
/// runs, and each finished utterance goes to the brain with its context.
extension ClientSession {
    /// Route `voice` into this session. Call again for each new session; the
    /// engine keeps running across reconnects.
    @MainActor public func attach(_ voice: ParakeetVoiceEngine) {
        voice.boundApp = { [weak self] in self?.utteranceApp() }
        voice.prefetchAX = { [weak self] app in await self?.prefetchAX(app) }
        voice.onSpeechStarted = { [weak self] app in self?.bargeIn(app: app) }
        voice.onTranscript = { [weak self] text, context, ax in self?.sendTranscript(text, context: context, ax: ax) }
        stopVoice = { [weak voice] in
            if Thread.isMainThread {
                MainActor.assumeIsolated { voice?.cancel() }
            } else {
                DispatchQueue.main.async { voice?.cancel() }
            }
        }
    }

    /// The app an utterance is about: the session's target when there is one,
    /// else the app the user works in, never OpenSkydive.
    func utteranceApp() -> BoundApp? {
        guard let target = config.targetApp else { return Apps.lastNonSelfFrontmostApp }
        return AXSearch.app(target: target, bound: capturer?.bound).map { BoundApp(pid: $0.processIdentifier, name: $0.localizedName ?? target) }
    }

    /// The user began to speak: stop the running action and aim what follows at `app`.
    public func bargeIn(app: BoundApp?) {
        halt(nack: nil)
        voice.flush()
        executor.bind(to: app?.pid)
        send(EventType.inputBargeIn, [String: String]())
    }

    /// Read `app`'s elements while the user is still speaking.
    @MainActor func prefetchAX(_ app: BoundApp?) async -> AXResult? {
        guard let app, let mapping = latest else { return nil }
        let id = "utt_" + UUID().uuidString.lowercased()
        if prefetched.count > 8 { prefetched.removeAll() }  // utterances that were never sent
        prefetched[id] = mapping
        return await withCheckedContinuation { c in
            axWork.async {
                let running = NSRunningApplication(processIdentifier: app.pid)
                let snap = AXSearch.snapshot(of: running, mapping: mapping)
                c.resume(returning: AXResult(queryID: id, app: snap.app, elements: snap.elements,
                                             windows: AXSearch.windowRects(of: running, mapping: mapping),
                                             frame: [mapping.shotW, mapping.shotH], truncated: snap.truncated))
            }
        }
    }

    /// Send one finished utterance. False when there is no connection.
    @discardableResult
    public func sendTranscript(_ text: String, context: VoiceContext, ax: AXResult?) -> Bool {
        guard connection.isOpen else { return false }
        resumeInput()
        send(EventType.inputTextFinal, finalPayload(text, context: context, ax: ax))
        return true
    }

    /// The snapshot is dropped when the frame geometry changed since it was
    /// read (the target window moved): its pixels would point elsewhere.
    func finalPayload(_ text: String, context: VoiceContext, ax: AXResult?) -> InputTextFinal {
        let mapping = ax.flatMap { prefetched.removeValue(forKey: $0.query_id) }
        return InputTextFinal(text: text, focusedIsText: context.focused.isTextField, focusedRole: context.focused.role,
                              appName: context.app?.name ?? "", appPID: context.app?.pid,
                              axSnapshot: mapping != nil && mapping == latest ? ax : nil)
    }

    // MARK: - ChatGPT sign-in (the answers arrive in `events.auth`)

    public func requestChatGPTStatus() { send(EventType.authChatGPTStatus, [String: String]()) }
    public func startChatGPTLogin() { send(EventType.authChatGPTLogin, [String: String]()) }
}
