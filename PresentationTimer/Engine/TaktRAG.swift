import Foundation

// MARK: - On-device RAG (dedicated retrieval interface)
//
// Retrieval is its own subsystem — not a pile of helpers inside the coach, writer, or
// views. The coach *asks* this store; it never embeds, never scans, never owns vectors.
//
//   TaktRAGCorpusBuilder  →  TaktRAGStore.ingest  →  TaktHashedLexicalEmbedder
//                                                      TaktVectorIndex (cosine)
//                         ←  retrieve(TaktRAGQuery)  ←
//
// Shipping embedder is hashed bag-of-words (deterministic, no model). A Neural Engine
// embedder conforms to `TaktRAGEmbedder` and swaps in at the store's init — the query
// shape does not change. See docs/ARCHITECTURE.md.

/// Where a chunk came from. Filters keep queries on one slide / one kind.
enum TaktRAGSourceKind: String, Equatable, Sendable, CaseIterable {
    case slideTitle
    case slideText
    case hook
    case talkingPoint
    case transition
    case transcript
    case recap
}

/// One retrievable unit. Identity is `id`; content identity is `contentHash` (dedup).
struct TaktRAGChunk: Equatable, Sendable {
    var id: String
    var kind: TaktRAGSourceKind
    var slideIndex: Int?
    var text: String
    var contentHash: UInt64
}

/// A query with a hard budget. Callers must pick `topK`; the store never returns more.
struct TaktRAGQuery: Equatable, Sendable {
    var text: String
    var topK: Int
    var minScore: Double
    var slideIndex: Int?
    var kinds: Set<TaktRAGSourceKind>?

    init(
        text: String,
        topK: Int = 4,
        minScore: Double = 0.12,
        slideIndex: Int? = nil,
        kinds: Set<TaktRAGSourceKind>? = nil
    ) {
        self.text = text
        self.topK = max(1, min(topK, 16))
        self.minScore = minScore
        self.slideIndex = slideIndex
        self.kinds = kinds
    }
}

struct TaktRAGHit: Equatable, Sendable {
    var chunk: TaktRAGChunk
    /// Cosine similarity in 0...1 for L2-normalized vectors (negative clamped to 0).
    var score: Double
}

struct TaktRAGResult: Equatable, Sendable {
    var hits: [TaktRAGHit]
    var candidateCount: Int
}

/// Turns text into a fixed-width L2-normalized vector. Implementations must be
/// deterministic for identical text and safe off the main actor.
protocol TaktRAGEmbedder: Sendable {
    var dimensions: Int { get }
    func embed(_ text: String) -> [Float]
}

/// The dedicated RAG surface. Ingest is explicit; retrieve is budgeted; nothing
/// happens on a timer.
protocol TaktRAGStore: Sendable {
    mutating func reset()
    /// Inserts or replaces by `chunk.id`. Same `contentHash` is a no-op (no re-embed).
    mutating func upsert(_ chunk: TaktRAGChunk)
    mutating func upsert(contentsOf chunks: [TaktRAGChunk])
    func retrieve(_ query: TaktRAGQuery) -> TaktRAGResult
    var chunkCount: Int { get }
}

// MARK: - Hashed lexical embedder (shipping default)

/// Feature-hashed bag of tokens into a small dense vector. Fast enough for a whole
/// deck (tens of chunks) in microseconds; stays off the 1 Hz path by construction.
struct TaktHashedLexicalEmbedder: TaktRAGEmbedder {
    let dimensions: Int

    init(dimensions: Int = 48) {
        self.dimensions = max(8, dimensions)
    }

    func embed(_ text: String) -> [Float] {
        var vector = [Float](repeating: 0, count: dimensions)
        let tokens = TaktTextTokens.tokens(of: text)
        guard !tokens.isEmpty else { return vector }
        for token in tokens {
            let bucket = Int(TaktTextTokens.fnv1a(token) % UInt64(dimensions))
            vector[bucket] += 1
        }
        var norm: Float = 0
        for value in vector { norm += value * value }
        let scale = sqrt(norm)
        guard scale > 0 else { return vector }
        for i in vector.indices { vector[i] /= scale }
        return vector
    }
}

// MARK: - Vector index

/// Dense cosine index over L2-normalized vectors. Linear scan is the right algorithm
/// at deck scale (dozens of chunks, not millions).
struct TaktVectorIndex: Sendable {
    private let dimensions: Int
    private var ids: [String] = []
    private var vectors: [[Float]] = []
    private var byID: [String: Int] = [:]

    init(dimensions: Int) {
        self.dimensions = dimensions
    }

    var count: Int { ids.count }

    mutating func upsert(id: String, vector: [Float]) {
        precondition(vector.count == dimensions)
        if let existing = byID[id] {
            vectors[existing] = vector
            return
        }
        byID[id] = ids.count
        ids.append(id)
        vectors.append(vector)
    }

    mutating func removeAll() {
        ids.removeAll(keepingCapacity: true)
        vectors.removeAll(keepingCapacity: true)
        byID.removeAll(keepingCapacity: true)
    }

    func scoredIDs(query: [Float], limit: Int) -> [(id: String, score: Double)] {
        precondition(query.count == dimensions)
        var scored: [(Int, Double)] = []
        scored.reserveCapacity(ids.count)
        for i in ids.indices {
            let score = Self.dot(query, vectors[i])
            if score > 0 {
                scored.append((i, Double(score)))
            }
        }
        scored.sort { $0.1 > $1.1 }
        if scored.count > limit { scored = Array(scored.prefix(limit)) }
        return scored.map { (ids[$0.0], $0.1) }
    }

    private static func dot(_ a: [Float], _ b: [Float]) -> Float {
        var sum: Float = 0
        for i in a.indices { sum += a[i] * b[i] }
        return sum
    }
}

// MARK: - In-memory store

/// Session-scoped RAG store. Lives for one rehearsal; discarded on stop.
/// Transcripts upsert a *single* slot per slide so partials never grow the index.
struct TaktInMemoryRAGStore: TaktRAGStore {
    private let embedder: any TaktRAGEmbedder
    private var index: TaktVectorIndex
    private var chunks: [String: TaktRAGChunk] = [:]
    private var hashes: [String: UInt64] = [:]

    init(embedder: any TaktRAGEmbedder = TaktHashedLexicalEmbedder()) {
        self.embedder = embedder
        self.index = TaktVectorIndex(dimensions: embedder.dimensions)
    }

    var chunkCount: Int { chunks.count }

    mutating func reset() {
        chunks.removeAll(keepingCapacity: true)
        hashes.removeAll(keepingCapacity: true)
        index.removeAll()
    }

    mutating func upsert(_ chunk: TaktRAGChunk) {
        if hashes[chunk.id] == chunk.contentHash, chunks[chunk.id] != nil {
            return
        }
        chunks[chunk.id] = chunk
        hashes[chunk.id] = chunk.contentHash
        index.upsert(id: chunk.id, vector: embedder.embed(chunk.text))
    }

    mutating func upsert(contentsOf newChunks: [TaktRAGChunk]) {
        for chunk in newChunks { upsert(chunk) }
    }

    func retrieve(_ query: TaktRAGQuery) -> TaktRAGResult {
        let queryVector = embedder.embed(query.text)
        // Over-fetch a little, then filter kinds/slide so topK is of *matching* hits.
        let overFetch = min(index.count, max(query.topK * 4, query.topK))
        let ranked = index.scoredIDs(query: queryVector, limit: max(overFetch, 1))
        var hits: [TaktRAGHit] = []
        hits.reserveCapacity(query.topK)
        for (id, score) in ranked {
            guard score >= query.minScore else { continue }
            guard let chunk = chunks[id] else { continue }
            if let slide = query.slideIndex, chunk.slideIndex != slide { continue }
            if let kinds = query.kinds, !kinds.contains(chunk.kind) { continue }
            hits.append(TaktRAGHit(chunk: chunk, score: score))
            if hits.count == query.topK { break }
        }
        return TaktRAGResult(hits: hits, candidateCount: index.count)
    }
}

// MARK: - Corpus builder (deck → chunks)

enum TaktRAGCorpusBuilder {
    static func chunks(from deck: TaktPitchDeck) -> [TaktRAGChunk] {
        var result: [TaktRAGChunk] = []
        result.reserveCapacity(deck.slides.count * 5)
        for slide in deck.slides {
            append(&result, id: "s\(slide.index).title", kind: .slideTitle, slide: slide.index, text: slide.title)
            append(&result, id: "s\(slide.index).hook", kind: .hook, slide: slide.index, text: slide.hook)
            if !slide.transition.isEmpty {
                append(&result, id: "s\(slide.index).transition", kind: .transition, slide: slide.index, text: slide.transition)
            }
            for (i, point) in slide.talkingPoints.enumerated() {
                append(&result, id: "s\(slide.index).p\(i)", kind: .talkingPoint, slide: slide.index, text: point)
            }
        }
        return result
    }

    /// One transcript slot per slide — upsert, never append. Partials replace finals.
    static func transcriptChunk(slideIndex: Int, text: String) -> TaktRAGChunk {
        make(id: "s\(slideIndex).transcript", kind: .transcript, slide: slideIndex, text: text)
    }

    static func recapChunk(slideIndex: Int, text: String) -> TaktRAGChunk {
        make(id: "s\(slideIndex).recap", kind: .recap, slide: slideIndex, text: text)
    }

    private static func append(
        _ result: inout [TaktRAGChunk],
        id: String,
        kind: TaktRAGSourceKind,
        slide: Int,
        text: String
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        result.append(make(id: id, kind: kind, slide: slide, text: trimmed))
    }

    static func make(id: String, kind: TaktRAGSourceKind, slide: Int?, text: String) -> TaktRAGChunk {
        TaktRAGChunk(
            id: id,
            kind: kind,
            slideIndex: slide,
            text: text,
            contentHash: TaktTextTokens.fnv1a(text)
        )
    }
}
