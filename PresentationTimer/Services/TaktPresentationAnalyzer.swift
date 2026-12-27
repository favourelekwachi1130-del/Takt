import Compression
import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

/// One slide read from a presentation on this iPhone. The pitch writer uses the
/// title and visible text; nothing is uploaded.
struct TaktAnalyzedSlide: Equatable, Codable, Sendable {
    var index: Int
    var title: String
    var text: String
}

struct TaktAnalyzedPresentation: Equatable, Codable, Sendable {
    var sourceName: String
    var slides: [TaktAnalyzedSlide]

    var pitchSlides: [TaktPitchSlide] {
        slides.map { slide in
            TaktPitchSlide(index: slide.index, title: slide.title, text: slide.text)
        }
    }
}

enum TaktPresentationAnalyzeError: Error, Equatable {
    case unreadable
    case empty
    case unsupported
}

/// Reads a presentation on-device: PDF pages, slide images, plain-text decks, and
/// PowerPoint slide XML. Scanned pages fall through to Vision OCR.
enum TaktPresentationAnalyzer {
    static let supportedTypes: [UTType] = [
        .pdf,
        .png,
        .jpeg,
        .heic,
        .plainText,
        UTType(filenameExtension: "md") ?? .plainText,
        UTType(filenameExtension: "pptx") ?? .data,
    ]

    static func analyze(url: URL) async throws -> TaktAnalyzedPresentation {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let name = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.lowercased()
        let slides: [TaktAnalyzedSlide]
        switch ext {
        case "pdf":
            slides = try analyzePDF(url: url)
        case "png", "jpg", "jpeg", "heic", "heif", "webp":
            slides = try analyzeImage(url: url)
        case "txt", "md", "markdown":
            slides = Self.slides(fromPlainText: try String(contentsOf: url, encoding: .utf8))
        case "pptx":
            slides = try analyzePPTX(url: url)
        default:
            if let type = UTType(filenameExtension: ext), type.conforms(to: .image) {
                slides = try analyzeImage(url: url)
            } else if let type = UTType(filenameExtension: ext), type.conforms(to: .pdf) {
                slides = try analyzePDF(url: url)
            } else {
                throw TaktPresentationAnalyzeError.unsupported
            }
        }
        let cleaned = slides.compactMap { slide -> TaktAnalyzedSlide? in
            let title = slide.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = slide.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty && text.isEmpty { return nil }
            return TaktAnalyzedSlide(index: slide.index, title: title, text: text)
        }
        .enumerated()
        .map { index, slide in
            TaktAnalyzedSlide(
                index: index,
                title: slide.title.isEmpty ? "Slide \(index + 1)" : slide.title,
                text: slide.text
            )
        }
        guard !cleaned.isEmpty else { throw TaktPresentationAnalyzeError.empty }
        return TaktAnalyzedPresentation(sourceName: name, slides: cleaned)
    }

    /// Split a plain-text deck on `---` or form feeds. The first line of each
    /// block is the title when it is short; the rest is the visible slide text.
    static func slides(fromPlainText text: String) -> [TaktAnalyzedSlide] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized
            .replacingOccurrences(of: "\u{000C}", with: "\n---\n")
            .components(separatedBy: "\n---\n")
        return blocks.enumerated().compactMap { index, block in
            slide(fromPageText: block, index: index)
        }
    }

    static func slide(fromPageText raw: String, index: Int) -> TaktAnalyzedSlide? {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let first = lines[0].trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespaces))
        let title: String
        let bodyLines: [String]
        if first.count <= 80 {
            title = first
            bodyLines = Array(lines.dropFirst())
        } else {
            title = "Slide \(index + 1)"
            bodyLines = lines
        }
        return TaktAnalyzedSlide(
            index: index,
            title: title,
            text: bodyLines.joined(separator: "\n")
        )
    }

    private static func analyzePDF(url: URL) throws -> [TaktAnalyzedSlide] {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw TaktPresentationAnalyzeError.unreadable
        }
        var slides: [TaktAnalyzedSlide] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            var text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count < 12, let image = render(page: page) {
                let ocr = (try? recognizeText(in: image)) ?? ""
                if ocr.count > text.count { text = ocr }
            }
            if let slide = slide(fromPageText: text, index: slides.count) {
                slides.append(slide)
            } else {
                slides.append(TaktAnalyzedSlide(index: slides.count, title: "Slide \(slides.count + 1)", text: ""))
            }
        }
        return slides
    }

    private static func analyzeImage(url: URL) throws -> [TaktAnalyzedSlide] {
        guard let image = UIImage(contentsOfFile: url.path)?.cgImage else {
            throw TaktPresentationAnalyzeError.unreadable
        }
        let text = try recognizeText(in: image)
        guard let slide = slide(fromPageText: text, index: 0) else {
            throw TaktPresentationAnalyzeError.empty
        }
        return [slide]
    }

    private static func analyzePPTX(url: URL) throws -> [TaktAnalyzedSlide] {
        let data = try Data(contentsOf: url)
        let files = try TaktZipReader.files(in: data)
        let slideNames = files.keys
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { slideNumber($0) < slideNumber($1) }
        guard !slideNames.isEmpty else { throw TaktPresentationAnalyzeError.unreadable }
        return slideNames.enumerated().compactMap { index, name in
            guard let xml = files[name].flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
            return slide(fromPageText: pptxText(from: xml), index: index)
        }
    }

    private static func slideNumber(_ path: String) -> Int {
        let digits = path.drop(while: { !$0.isNumber }).prefix(while: \.isNumber)
        return Int(digits) ?? 0
    }

    static func pptxText(from xml: String) -> String {
        let pattern = #"<a:t[^>]*>(.*?)</a:t>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return ""
        }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        let pieces: [String] = regex.matches(in: xml, options: [], range: range).compactMap { match in
            guard let inner = Range(match.range(at: 1), in: xml) else { return nil }
            return decodeXML(String(xml[inner])).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return pieces.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func decodeXML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    private static func render(page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
        return image.cgImage
    }

    private static func recognizeText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}

/// ZIP reader for PPTX packages. Reads the central directory so stored and
/// deflated entries work even when the local header leaves sizes for later.
enum TaktZipReader {
    static func files(in data: Data) throws -> [String: Data] {
        guard let eocd = endOfCentralDirectory(in: data) else {
            throw TaktPresentationAnalyzeError.unreadable
        }
        let entryCount = Int(data.uint16(at: eocd + 10))
        var offset = Int(data.uint32(at: eocd + 16))
        var files: [String: Data] = [:]
        for _ in 0..<entryCount {
            guard offset + 46 <= data.count, data.uint32(at: offset) == 0x02014b50 else {
                throw TaktPresentationAnalyzeError.unreadable
            }
            let method = data.uint16(at: offset + 10)
            let compressedSize = Int(data.uint32(at: offset + 20))
            let nameLength = Int(data.uint16(at: offset + 28))
            let extraLength = Int(data.uint16(at: offset + 30))
            let commentLength = Int(data.uint16(at: offset + 32))
            let localOffset = Int(data.uint32(at: offset + 42))
            let nameStart = offset + 46
            guard nameStart + nameLength <= data.count else {
                throw TaktPresentationAnalyzeError.unreadable
            }
            let name = String(data: data.subdata(in: nameStart..<(nameStart + nameLength)), encoding: .utf8) ?? ""
            if !name.hasSuffix("/") {
                files[name] = try payload(
                    in: data,
                    localOffset: localOffset,
                    compressedSize: compressedSize,
                    method: method
                )
            }
            offset = nameStart + nameLength + extraLength + commentLength
        }
        return files
    }

    private static func payload(
        in data: Data,
        localOffset: Int,
        compressedSize: Int,
        method: UInt16
    ) throws -> Data {
        guard localOffset + 30 <= data.count, data.uint32(at: localOffset) == 0x04034b50 else {
            throw TaktPresentationAnalyzeError.unreadable
        }
        let nameLength = Int(data.uint16(at: localOffset + 26))
        let extraLength = Int(data.uint16(at: localOffset + 28))
        let start = localOffset + 30 + nameLength + extraLength
        let end = start + compressedSize
        guard end <= data.count else { throw TaktPresentationAnalyzeError.unreadable }
        let compressed = data.subdata(in: start..<end)
        switch method {
        case 0:
            return compressed
        case 8:
            return try inflate(compressed)
        default:
            throw TaktPresentationAnalyzeError.unreadable
        }
    }

    private static func endOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let lower = max(0, data.count - 22 - 65_535)
        var index = data.count - 22
        while index >= lower {
            if data.uint32(at: index) == 0x06054b50 { return index }
            index -= 1
        }
        return nil
    }

    private static func inflate(_ data: Data) throws -> Data {
        var capacity = max(data.count * 4, 64 * 1024)
        while capacity <= 32 * 1024 * 1024 {
            var output = Data(count: capacity)
            let written = output.withUnsafeMutableBytes { dest -> Int in
                data.withUnsafeBytes { src -> Int in
                    guard let destBase = dest.bindMemory(to: UInt8.self).baseAddress,
                          let srcBase = src.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(
                        destBase,
                        capacity,
                        srcBase,
                        data.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if written > 0, written < capacity {
                output.count = written
                return output
            }
            if written == capacity {
                capacity *= 2
                continue
            }
            throw TaktPresentationAnalyzeError.unreadable
        }
        throw TaktPresentationAnalyzeError.unreadable
    }
}

private extension Data {
    func uint16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | UInt32(self[offset + 1]) << 8
            | UInt32(self[offset + 2]) << 16
            | UInt32(self[offset + 3]) << 24
    }
}
