import Foundation

/// Times the voice models on recorded speech, fed the way `ParakeetVoiceEngine`
/// feeds them: 256 ms chunks, the same pause, and the chunk before the first
/// loud one kept. Used by `freefall-client bench-voice`.
public enum VoiceBench {
    public struct Clip: Sendable {
        public let name: String
        public let text: String
        /// What a correct transcript must contain. Product names are left out:
        /// the model may spell them differently.
        public let words: [String]
    }

    public static let clips = [
        Clip(name: "short", text: "scroll down", words: ["scroll", "down"]),
        Clip(name: "medium", text: "click the search box and type hello world", words: ["click", "search", "box", "type", "hello", "world"]),
        Clip(name: "long", text: "please open Safari, snap it to the left half of the screen, and search for OpenSkydive benchmarks",
             words: ["open", "safari", "left", "half", "screen", "search", "benchmarks"]),
    ]

    /// Added after each clip, so the detector hears the speaker stop.
    public static let silence = 1.5
    /// Quieter than this (-40 dB) is silence.
    static let quiet: Float = 0.01

    public struct Measurement: Equatable, Sendable {
        /// From the last loud sample to the moment the engine knows the user
        /// stopped: the audio it had to wait for, plus the detector's own time.
        public var endpointMs: Double
        /// The detector's share of `endpointMs`.
        public var detectorMs: Double
        public var transcribeMs: Double
        /// A pause in the middle of a clip splits it, as it would in the app.
        public var utterances: Int
        public var text: String
    }

    public enum Failure: LocalizedError {
        case silent, noEndOfSpeech
        public var errorDescription: String? {
            switch self {
            case .silent: return "the clip is silent"
            case .noEndOfSpeech: return "the detector never reported the end of speech"
            }
        }
    }

    /// Run one clip through the models. `samples` ends with silence.
    public static func measure(_ samples: [Float], with models: VoiceModels,
                               pause: Double = ParakeetVoiceEngine.defaultEndOfSpeechPause) async throws -> Measurement {
        guard let lastLoud = samples.lastIndex(where: { abs($0) > quiet }) else { throw Failure.silent }
        await models.detector.reset()
        var utterances: [[Float]] = [], current: [Float]?, preRoll: [Float] = []
        var end: (sample: Int, ms: Double)?
        for start in stride(from: 0, through: samples.count - VoiceAudio.chunk, by: VoiceAudio.chunk) {
            let chunk = Array(samples[start..<start + VoiceAudio.chunk])
            let began = ContinuousClock.now
            let event = try await models.detector.process(chunk, pause: pause)
            let took = milliseconds(since: began)
            if event == .started, current == nil { current = preRoll }
            current?.append(contentsOf: chunk)
            if event == .ended, let done = current {
                utterances.append(done)
                current = nil
                end = (start + VoiceAudio.chunk, took)
            }
            preRoll = chunk
        }
        guard let end, current == nil else { throw Failure.noEndOfSpeech }

        let began = ContinuousClock.now
        var texts: [String] = []
        for utterance in utterances {
            texts.append(try await models.transcriber.transcribe(utterance).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let waited = Double(end.sample - 1 - lastLoud) / Double(VoiceAudio.sampleRate) * 1000
        return Measurement(endpointMs: waited + end.ms, detectorMs: end.ms, transcribeMs: milliseconds(since: began),
                           utterances: utterances.count, text: texts.filter { !$0.isEmpty }.joined(separator: " "))
    }

    /// Silence before run `run` of `runs`. Speech ends anywhere within a chunk,
    /// and where decides how long the detector waits, so the runs spread evenly over one.
    public static func lead(run: Int, of runs: Int) -> Int { VoiceAudio.chunk * run / max(1, runs) }

    /// The expected words `text` lacks, whatever its case and punctuation.
    public static func missing(_ words: [String], in text: String) -> [String] {
        let heard = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return words.filter { !heard.contains($0) }
    }

    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    public static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        (ContinuousClock.now - start) / .milliseconds(1)
    }
}
