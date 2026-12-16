import Foundation
import Testing
@testable import SkydriftClient

/// The arithmetic of `skydrift-client bench-voice`, with the fakes of `VoiceEngineTests`.
@MainActor @Suite struct VoiceBenchTests {
    private let fakes = VoiceEngineTests()
    private var models: VoiceModels { VoiceModels(detector: VoiceEngineTests.FakeDetector(), transcriber: fakes.transcriber) }

    private func audio(_ chunks: [[Float]]) -> [Float] { chunks.flatMap { $0 } }

    @Test func theWaitCountsFromTheLastLoudSample() async throws {
        let (loud, quiet) = (fakes.loud, fakes.quiet)
        let whole = try await VoiceBench.measure(audio([quiet, loud, loud, quiet, quiet, quiet]), with: models)
        // Two silent chunks end it, as in the app; the chunk before the first loud one is kept.
        #expect(abs(whole.endpointMs - whole.detectorMs - 512) < 0.1 && whole.utterances == 1)
        #expect(whole.text == "loud=\(2 * VoiceAudio.chunk) all=\(5 * VoiceAudio.chunk)")
        // Stopping halfway through a chunk adds the rest of it.
        let half = Array(loud.prefix(VoiceAudio.chunk / 2)) + quiet.prefix(VoiceAudio.chunk / 2)
        let part = try await VoiceBench.measure(audio([loud, half, quiet, quiet]), with: models)
        #expect(abs(part.endpointMs - part.detectorMs - 640) < 0.1)
    }

    @Test func aPauseSplitsAClipAndBothPartsCount() async throws {
        let (loud, quiet) = (fakes.loud, fakes.quiet)
        let m = try await VoiceBench.measure(audio([loud, quiet, quiet, loud, quiet, quiet]), with: models)
        #expect(m.utterances == 2 && m.text == "loud=4096 all=12288 loud=4096 all=16384")
        #expect(abs(m.endpointMs - m.detectorMs - 512) < 0.1)
    }

    @Test func clipsWithoutSpeechOrAnEndFail() async {
        await #expect(throws: VoiceBench.Failure.silent) { try await VoiceBench.measure([], with: models) }
        await #expect(throws: VoiceBench.Failure.silent) { try await VoiceBench.measure(fakes.quiet, with: models) }
        await #expect(throws: VoiceBench.Failure.noEndOfSpeech) { try await VoiceBench.measure(audio([fakes.loud, fakes.quiet]), with: models) }
    }

    @Test func runsSpreadOverOneChunk() {
        #expect((0..<4).map { VoiceBench.lead(run: $0, of: 4) } == [0, 1024, 2048, 3072])
        #expect(VoiceBench.lead(run: 0, of: 1) == 0)
    }

    @Test func wordsAreFoundWhateverTheirCaseAndPunctuation() {
        #expect(VoiceBench.missing(["scroll", "down"], in: "Scroll down.").isEmpty)
        #expect(VoiceBench.missing(["scroll", "down"], in: "scrolling, DOWN!") == ["scroll"])
        #expect(VoiceBench.missing(["a"], in: "") == ["a"])
        for clip in VoiceBench.clips { #expect(VoiceBench.missing(clip.words, in: clip.text).isEmpty, "\(clip.name)") }
    }

    @Test func medians() {
        #expect(VoiceBench.median([]) == nil && VoiceBench.median([3, 1, 2]) == 2 && VoiceBench.median([4, 1, 2, 3]) == 2.5)
    }
}
