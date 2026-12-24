import XCTest
@testable import PresentationTimer

final class TaktRAGTests: XCTestCase {

    private func deck() -> TaktPitchDeck {
        let slides = [
            TaktSlidePitch(
                index: 0,
                title: "The problem",
                role: .opening,
                hook: "Teams still build run-of-show by hand",
                talkingPoints: [
                    "Revenue doubled this year",
                    "Churn fell below two percent"
                ],
                transition: "Here is how we fix the clock"
            ),
            TaktSlidePitch(
                index: 1,
                title: "The ask",
                role: .closing,
                hook: "Raise the round and ship the coach",
                talkingPoints: ["Land the ask with a clear number"],
                transition: ""
            )
        ]
        let plan = TaktPitchPacingPlan(
            allocations: slides.map {
                TaktPitchSlideAllocation(index: $0.index, title: $0.title, seconds: 60, shareOfTalk: 0.5)
            },
            totalSeconds: 120,
            averageSecondsPerSlide: 60
        )
        return TaktPitchDeck(slides: slides, pacing: plan)
    }

    private func store(with deck: TaktPitchDeck) -> TaktInMemoryRAGStore {
        var store = TaktInMemoryRAGStore()
        store.upsert(contentsOf: TaktRAGCorpusBuilder.chunks(from: deck))
        return store
    }

    func testCorpusChunksOnePerField() {
        let chunks = TaktRAGCorpusBuilder.chunks(from: deck())
        XCTAssertEqual(chunks.filter { $0.kind == .talkingPoint }.count, 3)
        XCTAssertEqual(chunks.filter { $0.kind == .slideTitle }.count, 2)
        XCTAssertEqual(chunks.filter { $0.kind == .hook }.count, 2)
        XCTAssertEqual(chunks.filter { $0.kind == .transition }.count, 1) // last slide has empty transition
        XCTAssertFalse(chunks.contains { $0.kind == .transcript })
    }

    func testRetrieveTalkingPointForQuery() {
        var rag = store(with: deck())
        let result = rag.retrieve(
            TaktRAGQuery(text: "revenue doubled", topK: 2, kinds: [.talkingPoint])
        )
        XCTAssertFalse(result.hits.isEmpty)
        XCTAssertEqual(result.hits[0].chunk.kind, .talkingPoint)
        XCTAssertTrue(result.hits[0].chunk.text.lowercased().contains("revenue"))
        XCTAssertLessThanOrEqual(result.hits.count, 2)
    }

    func testSlideFilterDoesNotLeakOtherSlides() {
        var rag = store(with: deck())
        let result = rag.retrieve(
            TaktRAGQuery(text: "ask number", topK: 4, slideIndex: 0, kinds: [.talkingPoint, .hook])
        )
        XCTAssertTrue(result.hits.allSatisfy { $0.chunk.slideIndex == 0 })
    }

    func testTranscriptUpsertReplacesRatherThanGrows() {
        var rag = store(with: deck())
        let before = rag.chunkCount
        rag.upsert(TaktRAGCorpusBuilder.transcriptChunk(slideIndex: 0, text: "revenue"))
        rag.upsert(TaktRAGCorpusBuilder.transcriptChunk(slideIndex: 0, text: "revenue doubled this year"))
        XCTAssertEqual(rag.chunkCount, before + 1)
    }

    func testIdenticalContentHashSkipsReembed() {
        var rag = TaktInMemoryRAGStore()
        let chunk = TaktRAGCorpusBuilder.make(id: "a", kind: .hook, slide: 0, text: "Teams still build run-of-show by hand")
        rag.upsert(chunk)
        rag.upsert(chunk)
        XCTAssertEqual(rag.chunkCount, 1)
    }

    func testTopKIsHardCap() {
        var rag = store(with: deck())
        let result = rag.retrieve(TaktRAGQuery(text: "the talk clock coach ask", topK: 1, minScore: 0))
        XCTAssertEqual(result.hits.count, 1)
    }

    func testResetClearsIndex() {
        var rag = store(with: deck())
        XCTAssertGreaterThan(rag.chunkCount, 0)
        rag.reset()
        XCTAssertEqual(rag.chunkCount, 0)
        XCTAssertTrue(rag.retrieve(TaktRAGQuery(text: "revenue")).hits.isEmpty)
    }

    func testEmbedderIsDeterministicAndNormalized() {
        let embedder = TaktHashedLexicalEmbedder(dimensions: 48)
        let a = embedder.embed("Revenue doubled this year")
        let b = embedder.embed("Revenue doubled this year")
        XCTAssertEqual(a, b)
        let norm = a.reduce(0) { $0 + $1 * $1 }
        XCTAssertEqual(norm, 1, accuracy: 0.001)
    }

    func testEmptyTextYieldsZeroVector() {
        let embedder = TaktHashedLexicalEmbedder()
        XCTAssertTrue(embedder.embed("the and for").allSatisfy { $0 == 0 })
    }

    func testQueryTopKClampedToSixteen() {
        XCTAssertEqual(TaktRAGQuery(text: "x", topK: 99).topK, 16)
        XCTAssertEqual(TaktRAGQuery(text: "x", topK: 0).topK, 1)
    }

    func testInflectionMatchRejectsBarePrefixes() {
        XCTAssertTrue(TaktTextTokens.matches("revenue", in: ["revenues"]))
        XCTAssertFalse(TaktTextTokens.matches("plan", in: ["planet"]))
        XCTAssertFalse(TaktTextTokens.matches("form", in: ["format"]))
    }
}
