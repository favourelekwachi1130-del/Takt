import PDFKit
import UIKit
import XCTest
@testable import PresentationTimer

final class TaktPresentationPitchTests: XCTestCase {
    func testPlainTextDeckSplitsOnSlideBreaks() {
        let slides = TaktPresentationAnalyzer.slides(fromPlainText: """
        Opening
        We keep time for the room.

        ---

        The ask
        Fund the next rehearsal.
        """)
        XCTAssertEqual(slides.map(\.title), ["Opening", "The ask"])
        XCTAssertEqual(slides[0].text, "We keep time for the room.")
        XCTAssertEqual(slides[1].text, "Fund the next rehearsal.")
    }

    func testPowerPointXMLKeepsVisibleSlideText() {
        let xml = """
        <p:sld><p:cSld><p:spTree>
        <a:t>Retention</a:t>
        <a:t>Week-two return is 41%</a:t>
        </p:spTree></p:cSld></p:sld>
        """
        XCTAssertEqual(
            TaktPresentationAnalyzer.pptxText(from: xml),
            "Retention\nWeek-two return is 41%"
        )
    }

    func testPDFPagesBecomeSlidesWithTheirText() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("takt-pitch-\(UUID().uuidString).pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Opening" as NSString).draw(at: CGPoint(x: 48, y: 48), withAttributes: [
                .font: UIFont.systemFont(ofSize: 28),
            ])
            ("The room should leave knowing the ask." as NSString).draw(at: CGPoint(x: 48, y: 96), withAttributes: [
                .font: UIFont.systemFont(ofSize: 18),
            ])
            context.beginPage()
            ("Close" as NSString).draw(at: CGPoint(x: 48, y: 48), withAttributes: [
                .font: UIFont.systemFont(ofSize: 28),
            ])
            ("Ask for the pilot this week." as NSString).draw(at: CGPoint(x: 48, y: 96), withAttributes: [
                .font: UIFont.systemFont(ofSize: 18),
            ])
        }
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let presentation = try await TaktPresentationAnalyzer.analyze(url: url)
        XCTAssertEqual(presentation.slides.count, 2)
        XCTAssertTrue(presentation.slides[0].title.contains("Opening") || presentation.slides[0].text.contains("Opening"))
        XCTAssertTrue(
            presentation.slides.contains { $0.text.contains("pilot") || $0.title.contains("pilot") || $0.title.contains("Close") }
        )
    }

    func testStoredPowerPointPackageBecomesSlides() async throws {
        let slide = """
        <?xml version="1.0"?><p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><a:t>Pilot</a:t><a:t>Start with one team.</a:t></p:sld>
        """
        let package = storedZip(files: [
            "ppt/slides/slide1.xml": Data(slide.utf8),
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("takt-pitch-\(UUID().uuidString).pptx")
        try package.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let presentation = try await TaktPresentationAnalyzer.analyze(url: url)
        XCTAssertEqual(presentation.slides.count, 1)
        XCTAssertEqual(presentation.slides[0].title, "Pilot")
        XCTAssertEqual(presentation.slides[0].text, "Start with one team.")
    }

    func testAnalyzedSlidesWriteAPitchFromTheSlideText() async throws {
        let slides = [
            TaktPitchSlide(index: 0, title: "Opening", text: "The room loses the last five minutes."),
            TaktPitchSlide(index: 1, title: "The ask", text: "Fund one rehearsal coach.\nKeep the audio on the phone."),
        ]
        let brief = TaktPitchBrief(topic: "Takt", audience: "operators", slides: slides, totalSeconds: 180)
        let pitches = try await TaktAnalyzedPitchWriter().writePitch(for: brief)
        XCTAssertEqual(pitches.count, 2)
        XCTAssertTrue(pitches[0].hook.contains("last five minutes"))
        XCTAssertTrue(pitches[1].talkingPoints.contains { $0.contains("rehearsal coach") })
        XCTAssertTrue(pitches[1].talkingPoints.contains { $0.contains("audio on the phone") })

        let deck = try await TaktPitchDeckComposer(writer: TaktOnDevicePitchWriter(fallback: TaktAnalyzedPitchWriter()))
            .composeDeck(for: brief)
        XCTAssertEqual(deck.slides.count, 2)
        XCTAssertTrue(deck.slides[0].hook.contains("last five minutes") || !deck.slides[0].hook.isEmpty)
    }

    func testFoundationParserKeepsOnePitchPerSlide() throws {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("Foundation Models parser ships with the iOS 26 writer.")
        }
        let brief = TaktPitchBrief(
            topic: "Takt",
            slides: [
                TaktPitchSlide(index: 0, title: "Opening", text: "Time the room."),
                TaktPitchSlide(index: 1, title: "Close", text: "Ask for the pilot."),
            ],
            totalSeconds: 120
        )
        let raw = """
        SLIDE 1
        HOOK: Start with the clock.
        POINT: Name the lost minutes.
        TRANSITION: Then the ask.
        SLIDE 2
        HOOK: Ask for the pilot.
        POINT: One team this week.
        TRANSITION:
        """
        let pitches = TaktFoundationPitchWriter.parse(raw, brief: brief)
        XCTAssertEqual(pitches?.count, 2)
        XCTAssertEqual(pitches?.first?.hook, "Start with the clock.")
        XCTAssertEqual(pitches?.last?.transition, "")
        #else
        throw XCTSkip("Foundation Models is not in this SDK.")
        #endif
    }

    private func storedZip(files: [String: Data]) -> Data {
        var local = Data()
        var central = Data()
        var entries: [(name: Data, offset: Int, size: Int, crc: UInt32)] = []
        for (name, payload) in files.sorted(by: { $0.key < $1.key }) {
            let nameData = Data(name.utf8)
            let crc = crc32(payload)
            let offset = local.count
            local.append(contentsOf: u32(0x04034b50))
            local.append(contentsOf: u16(20))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u32(crc))
            local.append(contentsOf: u32(UInt32(payload.count)))
            local.append(contentsOf: u32(UInt32(payload.count)))
            local.append(contentsOf: u16(UInt16(nameData.count)))
            local.append(contentsOf: u16(0))
            local.append(nameData)
            local.append(payload)
            entries.append((nameData, offset, payload.count, crc))
        }
        let centralOffset = local.count
        for entry in entries {
            central.append(contentsOf: u32(0x02014b50))
            central.append(contentsOf: u16(20))
            central.append(contentsOf: u16(20))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u32(entry.crc))
            central.append(contentsOf: u32(UInt32(entry.size)))
            central.append(contentsOf: u32(UInt32(entry.size)))
            central.append(contentsOf: u16(UInt16(entry.name.count)))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u16(0))
            central.append(contentsOf: u32(0))
            central.append(contentsOf: u32(UInt32(entry.offset)))
            central.append(entry.name)
        }
        var end = Data()
        end.append(contentsOf: u32(0x06054b50))
        end.append(contentsOf: u16(0))
        end.append(contentsOf: u16(0))
        end.append(contentsOf: u16(UInt16(entries.count)))
        end.append(contentsOf: u16(UInt16(entries.count)))
        end.append(contentsOf: u32(UInt32(central.count)))
        end.append(contentsOf: u32(UInt32(centralOffset)))
        end.append(contentsOf: u16(0))
        return local + central + end
    }

    private func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xff), UInt8(value >> 8)]
    }

    private func u32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 24) & 0xff),
        ]
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1
            }
        }
        return crc ^ 0xffff_ffff
    }
}
