import Foundation
import Testing
import WeeveAI
import WeeveCore
@testable import CaptureFeature

struct TranscriptAssemblerTests {
    @Test func partialUpdatesOnlyChangeVolatileText() {
        var assembler = TranscriptAssembler()

        assembler.apply(TranscriptionUpdate(text: "Hello", isFinal: false, start: 0, duration: 1))
        assembler.apply(TranscriptionUpdate(text: "Hello world", isFinal: false, start: 0, duration: 2))

        #expect(assembler.segments.isEmpty)
        #expect(assembler.volatileText == "Hello world")
    }

    @Test func finalUpdateBecomesSegmentAndClearsVolatileText() {
        var assembler = TranscriptAssembler()

        assembler.apply(TranscriptionUpdate(text: "Hello wor", isFinal: false, start: 0, duration: 2))
        assembler.apply(TranscriptionUpdate(text: "Hello world.", isFinal: true, start: 0, duration: 2.5))

        #expect(assembler.segments.count == 1)
        #expect(assembler.segments[0].text == "Hello world.")
        #expect(assembler.segments[0].startTime == 0)
        #expect(assembler.segments[0].endTime == 2.5)
        #expect(assembler.volatileText.isEmpty)
    }

    @Test func emptyFinalUpdateIsDropped() {
        var assembler = TranscriptAssembler()

        assembler.apply(TranscriptionUpdate(text: "", isFinal: true, start: 0, duration: 1))

        #expect(assembler.segments.isEmpty)
    }

    @Test func finalizePromotesDanglingPartial() {
        var assembler = TranscriptAssembler()

        assembler.apply(TranscriptionUpdate(text: "First part.", isFinal: true, start: 0, duration: 3))
        assembler.apply(TranscriptionUpdate(text: "Unfinished thought", isFinal: false, start: 3, duration: 1))
        assembler.finalize(elapsed: 5)

        #expect(assembler.segments.count == 2)
        #expect(assembler.segments[1].text == "Unfinished thought")
        #expect(assembler.segments[1].startTime == 3)
        #expect(assembler.segments[1].endTime == 5)
    }

    @Test func finalizeWithoutPartialDoesNothing() {
        var assembler = TranscriptAssembler()

        assembler.finalize(elapsed: 5)

        #expect(assembler.segments.isEmpty)
    }
}
