import Foundation
import Testing
import WeeveAI
import WeeveCore
@testable import WeeveKMPBridge

@MainActor
struct KMPTranscriptAssemblerTests {
    @Test func assemblesFinalsAndDanglingPartial() {
        let assembler = KMPTranscriptAssembler()
        assembler.apply(TranscriptionUpdate(
            text: "First",
            isFinal: true,
            start: 0,
            duration: 2))
        assembler.apply(TranscriptionUpdate(
            text: "Partial",
            isFinal: false,
            start: 2,
            duration: 1))

        assembler.finalize(elapsed: 4)

        #expect(assembler.segments.map(\.text) == ["First", "Partial"])
        #expect(assembler.segments.last?.startTime == 2)
        #expect(assembler.segments.last?.endTime == 4)
        #expect(assembler.duration == 4)
        #expect(assembler.volatileText.isEmpty)
    }

    @Test func synchronizingPreservesNativeSegmentIdentity() {
        let assembler = KMPTranscriptAssembler()
        assembler.apply(TranscriptionUpdate(
            text: "First",
            isFinal: true,
            start: 0,
            duration: 1))
        let firstID = assembler.segments[0].id

        assembler.apply(TranscriptionUpdate(
            text: "Second",
            isFinal: true,
            start: 1,
            duration: 1))

        #expect(assembler.segments[0].id == firstID)
        #expect(assembler.segments[1].id != firstID)
    }
}
