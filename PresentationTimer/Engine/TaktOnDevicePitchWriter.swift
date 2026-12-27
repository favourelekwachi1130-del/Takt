import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Shipping pitch writer. It reads the analyzed slides on this iPhone and writes
/// a hook, talking points, and a transition for each one. When the on-device
/// Foundation Model is available it writes from that slide text; otherwise the
/// content-aware writer stays on device and uses the same slide text.
struct TaktOnDevicePitchWriter: TaktPitchWriterEngine {
    var fallback: any TaktPitchWriterEngine = TaktAnalyzedPitchWriter()

    init(fallback: any TaktPitchWriterEngine = TaktAnalyzedPitchWriter()) {
        self.fallback = fallback
    }

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        if let written = await foundationPitch(for: brief) {
            return written
        }
        return try await fallback.writePitch(for: brief)
    }

    private func foundationPitch(for brief: TaktPitchBrief) async -> [TaktSlidePitch]? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await TaktFoundationPitchWriter.write(brief)
        }
        #endif
        return nil
    }
}

/// Writes a pitch from the slide text that was read on device. Slides with no
/// extracted text keep the role-and-tone draft so a count-only brief still works.
struct TaktAnalyzedPitchWriter: TaktPitchWriterEngine {
    var templates = TaktTemplatePitchWriter()

    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] {
        let templated = try await templates.writePitch(for: brief)
        let count = brief.slides.count
        return zip(brief.slides, templated).map { slide, fallback in
            let visible = slide.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !visible.isEmpty else { return fallback }
            let role = TaktSlideRole.role(for: slide.index, count: count)
            let points = talkingPoints(from: visible, slide: slide, brief: brief, role: role)
            return TaktSlidePitch(
                index: slide.index,
                title: slide.title.isEmpty ? fallback.title : slide.title,
                role: role,
                hook: hook(from: visible, slide: slide, brief: brief, role: role),
                talkingPoints: points,
                transition: fallback.transition
            )
        }
    }

    private func hook(from text: String, slide: TaktPitchSlide, brief: TaktPitchBrief, role: TaktSlideRole) -> String {
        let claim = firstClaim(in: text) ?? spokenTitle(slide, topic: brief.topic)
        switch role {
        case .opening:
            return "Open on this slide: \(claim)"
        case .core:
            return "Land this slide in your own words: \(claim)"
        case .closing:
            return "Close on this slide: \(claim)"
        }
    }

    private func talkingPoints(
        from text: String,
        slide: TaktPitchSlide,
        brief: TaktPitchBrief,
        role: TaktSlideRole
    ) -> [String] {
        var points = bulletLines(in: text)
        if points.isEmpty {
            points = sentences(in: text)
        }
        if points.isEmpty {
            points = [firstClaim(in: text) ?? spokenTitle(slide, topic: brief.topic)]
        }
        let clipped = points.prefix(4).map { line in
            "Say, without reading the slide: \(line)"
        }
        if role == .closing, clipped.count < 4 {
            return Array(clipped) + ["Leave them with the last line of this slide, in one sentence."]
        }
        return Array(clipped)
    }

    private func bulletLines(in text: String) -> [String] {
        text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line -> String in
                var value = line
                for prefix in ["- ", "• ", "* ", "– "] where value.hasPrefix(prefix) {
                    value = String(value.dropFirst(prefix.count))
                }
                return value.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    private func sentences(in text: String) -> [String] {
        text
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 12 }
    }

    private func firstClaim(in text: String) -> String? {
        bulletLines(in: text).first ?? sentences(in: text).first
    }

    private func spokenTitle(_ slide: TaktPitchSlide, topic: String) -> String {
        let title = slide.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? topic : title
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
enum TaktFoundationPitchWriter {
    static func write(_ brief: TaktPitchBrief) async -> [TaktSlidePitch]? {
        let model = SystemLanguageModel.default
        guard model.availability == .available else { return nil }
        let session = LanguageModelSession(
            instructions: "You write a spoken pitch from presentation slides. Use only the slide text. Do not invent numbers, names, or claims."
        )
        do {
            let response = try await session.respond(
                to: prompt(for: brief),
                options: GenerationOptions(samplingMode: .greedy)
            )
            return parse(response.content, brief: brief)
        } catch {
            return nil
        }
    }

    static func prompt(for brief: TaktPitchBrief) -> String {
        let slides = brief.slides.map { slide in
            """
            Slide \(slide.index + 1)
            Title: \(slide.title)
            Text:
            \(slide.text)
            """
        }.joined(separator: "\n\n")
        return """
        Topic: \(brief.topic)
        Audience: \(brief.audience)
        Tone: \(brief.tone.displayName)
        Return one block per slide, in order, exactly in this form:
        SLIDE <n>
        HOOK: <one spoken line>
        POINT: <talking point>
        POINT: <talking point>
        TRANSITION: <handoff or empty on the last slide>

        \(slides)
        """
    }

    static func parse(_ raw: String, brief: TaktPitchBrief) -> [TaktSlidePitch]? {
        let blocks = raw.components(separatedBy: "SLIDE ").dropFirst()
        guard blocks.count == brief.slides.count else { return nil }
        var pitches: [TaktSlidePitch] = []
        for (offset, block) in blocks.enumerated() {
            let lines = block.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            let hook = value(in: lines, prefix: "HOOK:")
            let points = lines.compactMap { line -> String? in
                guard line.uppercased().hasPrefix("POINT:") else { return nil }
                return String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            let transition = value(in: lines, prefix: "TRANSITION:")
            guard !hook.isEmpty, !points.isEmpty else { return nil }
            let slide = brief.slides[offset]
            pitches.append(
                TaktSlidePitch(
                    index: slide.index,
                    title: slide.title,
                    role: TaktSlideRole.role(for: slide.index, count: brief.slides.count),
                    hook: hook,
                    talkingPoints: Array(points.prefix(4)),
                    transition: offset == brief.slides.count - 1 ? "" : transition
                )
            )
        }
        return pitches
    }

    private static func value(in lines: [String], prefix: String) -> String {
        guard let line = lines.first(where: { $0.uppercased().hasPrefix(prefix) }) else { return "" }
        return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
    }
}
#endif
