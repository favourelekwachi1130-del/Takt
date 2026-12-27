import Foundation

/// Sounds the meeting listener can name on screen. Labels stay descriptive.
/// The app never invents a person's name from a voice.
enum TaktHeardSound: String, Codable, Sendable, CaseIterable {
    case voice
    case music
    case laughter
    case cough
    case scream
    case cry
    case sneeze
    case sigh
    case gasp
    case applause
    case throatClear
    case whisper

    var displayName: String {
        switch self {
        case .voice: return "Voice"
        case .music: return "Music"
        case .laughter: return "Laughter"
        case .cough: return "Cough"
        case .scream: return "Scream"
        case .cry: return "Cry"
        case .sneeze: return "Sneeze"
        case .sigh: return "Sigh"
        case .gasp: return "Gasp"
        case .applause: return "Applause"
        case .throatClear: return "Throat clear"
        case .whisper: return "Whisper"
        }
    }

    /// Immediate on-screen copy when this sound is first heard.
    var liveNotice: String {
        switch self {
        case .voice: return "Voice detected."
        case .music: return "Music detected."
        case .laughter: return "Laughter captured."
        case .cough: return "Cough captured."
        case .scream: return "Scream captured."
        case .cry: return "Cry captured."
        case .sneeze: return "Sneeze captured."
        case .sigh: return "Sigh captured."
        case .gasp: return "Gasp captured."
        case .applause: return "Applause captured."
        case .throatClear: return "Throat clear captured."
        case .whisper: return "Whisper captured."
        }
    }

    var isVoiceFamily: Bool {
        self == .voice || self == .whisper
    }
}

/// One captured non-transcript sound, timed from the start of the meeting.
struct TaktCapturedSound: Equatable, Codable, Sendable, Identifiable {
    var id: UUID
    var kind: TaktHeardSound
    var startedAt: TimeInterval
    var duration: TimeInterval
    var confidence: Double

    init(
        id: UUID = UUID(),
        kind: TaktHeardSound,
        startedAt: TimeInterval,
        duration: TimeInterval,
        confidence: Double
    ) {
        self.id = id
        self.kind = kind
        self.startedAt = startedAt
        self.duration = duration
        self.confidence = min(max(confidence, 0), 1)
    }
}

/// Snapshot of what the live analyzer currently hears.
struct TaktVoiceSenseSnapshot: Equatable, Sendable {
    var notice: String?
    var active: [TaktHeardSound]
    var events: [TaktCapturedSound]
    var voiceActive: Bool
}

/// Traits that stay relatively stable for one person's voice: pitch, spread,
/// harmonic strength, and where the energy sits in the spectrum.
struct TaktVoicePrint: Equatable, Sendable {
    var f0: Double
    var f0Spread: Double
    var centroid: Double
    var harmonicity: Double
    var energy: Double
    var lowBand: Double
    var midBand: Double
    var highBand: Double
    var zeroCrossing: Double

    var isUsable: Bool {
        f0 >= 70 && f0 <= 420 && energy > 0.008 && harmonicity >= 0.28
    }

    /// 0 is identical. Values above ~0.22 usually belong to different voices.
    func distance(to other: TaktVoicePrint) -> Double {
        let f0 = abs(log(max(self.f0, 1)) - log(max(other.f0, 1))) / log(2)
        let spread = abs(self.f0Spread - other.f0Spread) / 80
        let centroid = abs(self.centroid - other.centroid) / 1_800
        let harmonic = abs(self.harmonicity - other.harmonicity)
        let low = abs(self.lowBand - other.lowBand)
        let mid = abs(self.midBand - other.midBand)
        let high = abs(self.highBand - other.highBand)
        let zcr = abs(self.zeroCrossing - other.zeroCrossing) / 0.25
        return (f0 * 0.38)
            + (spread * 0.08)
            + (centroid * 0.16)
            + (harmonic * 0.1)
            + (low * 0.08)
            + (mid * 0.08)
            + (high * 0.06)
            + (zcr * 0.06)
    }

    func matches(_ other: TaktVoicePrint, threshold: Double = TaktVoiceIdentity.matchThreshold) -> Bool {
        guard isUsable, other.isUsable else { return false }
        if abs(f0 - other.f0) > 55 { return false }
        return distance(to: other) <= threshold
    }

    /// A second person stays a second person. Extra cluster ids merge only when
    /// the print is still the same voice, not merely nearer than a stranger.
    func isClearlyDifferent(from other: TaktVoicePrint) -> Bool {
        guard isUsable, other.isUsable else { return false }
        if abs(f0 - other.f0) > 55 { return true }
        return distance(to: other) > TaktVoiceIdentity.clearlyDifferentDistance
    }
}

/// One analysis hop of 16 kHz mono audio.
struct TaktVoiceFrame: Equatable, Sendable {
    var rms: Double
    var zeroCrossing: Double
    var f0: Double?
    var harmonicity: Double
    var centroid: Double
    var lowBand: Double
    var midBand: Double
    var highBand: Double
}

enum TaktVoiceAnalyzer {
    static let sampleRate: Double = 16_000
    static let frameLength = 640
    static let hopLength = 320
    /// About 80 ms of voiced frames before the screen is told a voice is present.
    static let voiceHoldFrames = 3
    static let silenceRMS = 0.012
    static let voiceRMS = 0.018

    static func frames(in samples: [Float]) -> [TaktVoiceFrame] {
        guard samples.count >= frameLength else { return [] }
        var result: [TaktVoiceFrame] = []
        var start = 0
        while start + frameLength <= samples.count {
            result.append(frame(Array(samples[start..<(start + frameLength)])))
            start += hopLength
        }
        return result
    }

    static func frame(_ samples: [Float]) -> TaktVoiceFrame {
        let rms = rootMeanSquare(samples)
        let zcr = zeroCrossingRate(samples)
        let pitch = pitchEstimate(samples)
        let bands = bandEnergies(samples)
        return TaktVoiceFrame(
            rms: rms,
            zeroCrossing: zcr,
            f0: pitch.f0,
            harmonicity: pitch.harmonicity,
            centroid: spectralCentroid(samples),
            lowBand: bands.low,
            midBand: bands.mid,
            highBand: bands.high
        )
    }

    /// Fast reading used for the live banner. DSP runs on the same tap as capture.
    static func reading(from samples: [Float]) -> TaktHeardSound? {
        let frames = frames(in: samples)
        guard !frames.isEmpty else { return nil }
        return classify(frames: frames)
    }

    static func classify(frames: [TaktVoiceFrame]) -> TaktHeardSound? {
        let voiced = frames.filter { $0.rms >= voiceRMS }
        guard !voiced.isEmpty else { return nil }

        if looksLikeScream(voiced) { return .scream }
        if looksLikeCough(frames) { return .cough }
        if looksLikeLaughter(frames) { return .laughter }
        if looksLikeMusic(voiced) { return .music }
        if looksLikeWhisper(voiced) { return .whisper }
        if looksLikeVoice(voiced) { return .voice }
        if voiced.contains(where: { $0.rms >= 0.08 && $0.harmonicity < 0.22 && $0.zeroCrossing > 0.18 }) {
            return .cough
        }
        return nil
    }

    static func print(from samples: [Float]) -> TaktVoicePrint? {
        let voiced = frames(in: samples).filter {
            $0.rms >= voiceRMS && ($0.f0 ?? 0) >= 70 && $0.harmonicity >= 0.28
        }
        guard voiced.count >= 4 else { return nil }
        let f0s = voiced.compactMap(\.f0).sorted()
        guard let median = median(f0s) else { return nil }
        let spread = (f0s.last ?? median) - (f0s.first ?? median)
        return TaktVoicePrint(
            f0: median,
            f0Spread: spread,
            centroid: mean(voiced.map(\.centroid)),
            harmonicity: mean(voiced.map(\.harmonicity)),
            energy: mean(voiced.map(\.rms)),
            lowBand: mean(voiced.map(\.lowBand)),
            midBand: mean(voiced.map(\.midBand)),
            highBand: mean(voiced.map(\.highBand)),
            zeroCrossing: mean(voiced.map(\.zeroCrossing))
        )
    }

    static func rootMeanSquare(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for sample in samples {
            let value = Double(sample)
            sum += value * value
        }
        return sqrt(sum / Double(samples.count))
    }

    static func zeroCrossingRate(_ samples: [Float]) -> Double {
        guard samples.count > 1 else { return 0 }
        var crossings = 0
        for index in 1..<samples.count {
            if (samples[index - 1] >= 0) != (samples[index] >= 0) {
                crossings += 1
            }
        }
        return Double(crossings) / Double(samples.count - 1)
    }

    /// Autocorrelation pitch in the human speaking range, plus a harmonicity score.
    static func pitchEstimate(_ samples: [Float]) -> (f0: Double?, harmonicity: Double) {
        let minLag = Int(sampleRate / 500)
        let maxLag = min(samples.count / 2, Int(sampleRate / 70))
        guard maxLag > minLag + 2 else { return (nil, 0) }

        var bestLag = 0
        var bestCorr = 0.0
        var energy = 0.0
        for sample in samples {
            energy += Double(sample) * Double(sample)
        }
        guard energy > 1e-8 else { return (nil, 0) }

        for lag in minLag...maxLag {
            var corr = 0.0
            let limit = samples.count - lag
            for index in 0..<limit {
                corr += Double(samples[index]) * Double(samples[index + lag])
            }
            if corr > bestCorr {
                bestCorr = corr
                bestLag = lag
            }
        }
        let harmonicity = min(max(bestCorr / energy, 0), 1)
        guard bestLag > 0, harmonicity >= 0.28 else { return (nil, harmonicity) }
        return (sampleRate / Double(bestLag), harmonicity)
    }

    /// Magnitude-weighted frequency centroid. Speech sits lower than a scream.
    static func spectralCentroid(_ samples: [Float]) -> Double {
        let count = samples.count
        guard count > 2 else { return 0 }
        var weighted = 0.0
        var total = 0.0
        let half = count / 2
        for bin in 1...half {
            var real = 0.0
            var imaginary = 0.0
            let step = 2.0 * Double.pi * Double(bin) / Double(count)
            for index in 0..<count {
                let window = 0.5 - 0.5 * cos(2.0 * Double.pi * Double(index) / Double(count - 1))
                let sample = Double(samples[index]) * window
                let angle = step * Double(index)
                real += sample * cos(angle)
                imaginary -= sample * sin(angle)
            }
            let magnitude = sqrt(real * real + imaginary * imaginary)
            let frequency = Double(bin) * sampleRate / Double(count)
            weighted += magnitude * frequency
            total += magnitude
        }
        guard total > 1e-12 else { return 0 }
        return weighted / total
    }

    /// Rough band split using moving averages as cheap low-pass filters.
    static func bandEnergies(_ samples: [Float]) -> (low: Double, mid: Double, high: Double) {
        let low = movingAverage(samples, width: 16)
        let mid = zip(movingAverage(samples, width: 6), low).map { $0 - $1 }
        let high = zip(samples.map(Double.init), movingAverage(samples, width: 6)).map { $0 - $1 }
        let lowE = rootMeanSquare(low.map(Float.init))
        let midE = rootMeanSquare(mid.map(Float.init))
        let highE = rootMeanSquare(high.map(Float.init))
        let total = max(lowE + midE + highE, 1e-9)
        return (lowE / total, midE / total, highE / total)
    }

    private static func looksLikeVoice(_ frames: [TaktVoiceFrame]) -> Bool {
        let speech = frames.filter { frame in
            guard frame.rms >= voiceRMS,
                  let f0 = frame.f0,
                  f0 >= 70, f0 <= 420 else { return false }
            if frame.harmonicity >= 0.3 && frame.zeroCrossing < 0.22 {
                return true
            }
            // Room noise lifts zero crossings. A pitched harmonic frame is still speech.
            return frame.harmonicity >= 0.28 && frame.zeroCrossing < 0.34
        }
        return speech.count >= max(2, frames.count / 4)
    }

    private static func looksLikeWhisper(_ frames: [TaktVoiceFrame]) -> Bool {
        let quiet = frames.filter {
            $0.rms >= silenceRMS
                && $0.rms < 0.05
                && $0.harmonicity < 0.32
                && $0.zeroCrossing > 0.08
                && $0.zeroCrossing < 0.28
                && $0.midBand + $0.highBand > 0.45
        }
        return quiet.count >= max(3, frames.count / 3) && !looksLikeVoice(frames)
    }

    private static func looksLikeMusic(_ frames: [TaktVoiceFrame]) -> Bool {
        let harmonic = frames.filter { $0.harmonicity >= 0.45 && $0.rms >= voiceRMS }
        guard harmonic.count >= max(4, frames.count / 2) else { return false }
        let f0s = harmonic.compactMap(\.f0)
        guard f0s.count >= 4, let mid = median(f0s) else { return false }
        let spread = (f0s.max() ?? mid) - (f0s.min() ?? mid)
        let energy = harmonic.map(\.rms)
        let modulation = coefficientOfVariation(energy)
        // Music holds pitch and energy steadier than conversational speech.
        return spread < 18 && modulation < 0.22 && mid >= 80
    }

    private static func looksLikeLaughter(_ frames: [TaktVoiceFrame]) -> Bool {
        guard frames.count >= 8 else { return false }
        let peaks = energyPeaks(frames.map(\.rms), floor: voiceRMS)
        guard peaks >= 3 else { return false }
        let meanZCR = mean(frames.map(\.zeroCrossing))
        let harmonic = mean(frames.map(\.harmonicity))
        return meanZCR > 0.08 && harmonic > 0.18 && harmonic < 0.62
    }

    private static func looksLikeCough(_ frames: [TaktVoiceFrame]) -> Bool {
        let loud = frames.filter { $0.rms >= 0.07 }
        guard !loud.isEmpty, loud.count <= max(6, frames.count / 2) else { return false }
        let harmonic = mean(loud.map(\.harmonicity))
        let zcr = mean(loud.map(\.zeroCrossing))
        return harmonic < 0.3 && zcr > 0.12
    }

    private static func looksLikeScream(_ frames: [TaktVoiceFrame]) -> Bool {
        let loud = frames.filter { $0.rms >= 0.12 }
        guard loud.count >= 3 else { return false }
        let highPitch = loud.filter { frame in
            if (frame.f0 ?? 0) >= 380 { return true }
            // Broadband noise can sit high in the spectrum without being a scream.
            return frame.centroid >= 2_400 && frame.harmonicity >= 0.28
        }
        return highPitch.count >= max(2, loud.count / 2)
    }

    private static func energyPeaks(_ values: [Double], floor: Double) -> Int {
        guard values.count >= 3 else { return 0 }
        var peaks = 0
        for index in 1..<(values.count - 1) {
            if values[index] >= floor,
               values[index] > values[index - 1],
               values[index] >= values[index + 1] {
                peaks += 1
            }
        }
        return peaks
    }

    private static func movingAverage(_ samples: [Float], width: Int) -> [Double] {
        guard width > 1, !samples.isEmpty else { return samples.map(Double.init) }
        var result = Array(repeating: 0.0, count: samples.count)
        var running = 0.0
        for index in samples.indices {
            running += Double(samples[index])
            if index >= width {
                running -= Double(samples[index - width])
            }
            let count = min(index + 1, width)
            result[index] = running / Double(count)
        }
        return result
    }

    private static func coefficientOfVariation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let average = mean(values)
        guard average > 1e-9 else { return 0 }
        let variance = values.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(values.count)
        return sqrt(variance) / average
    }

    private static func mean(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }
}

/// Merges diarization clusters that belong to the same voice, even when the
/// windows did not overlap. Prints stay on this iPhone and never become names.
enum TaktVoiceIdentity {
    static let matchThreshold = 0.22

    static func unify(
        _ spans: [TaktTimedSpeaker],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [TaktTimedSpeaker] {
        guard !spans.isEmpty, !samples.isEmpty, sampleRate > 0 else { return spans }
        var prints: [String: TaktVoicePrint] = [:]
        for cluster in Set(spans.map(\.clusterID)) {
            let clip = clip(for: cluster, spans: spans, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
            if let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable {
                prints[cluster] = print
            }
        }
        guard prints.count >= 2 else {
            return boundExtraClusters(spans, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
        }

        var parent: [String: String] = [:]
        for id in prints.keys { parent[id] = id }

        func root(_ id: String) -> String {
            var current = id
            while let next = parent[current], next != current {
                current = next
            }
            return current
        }

        let ids = Array(prints.keys)
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                guard let left = prints[ids[i]], let right = prints[ids[j]] else { continue }
                if left.matches(right) {
                    let a = root(ids[i])
                    let b = root(ids[j])
                    if a != b {
                        parent[b] = a
                    }
                }
            }
        }

        let merged = spans.map { span in
            var next = span
            if prints[span.clusterID] != nil {
                next.clusterID = root(span.clusterID)
            }
            return next
        }
        return boundExtraClusters(merged, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
    }

    /// After clustering, merge an extra cluster into a stable speaker when that
    /// extra voice is not clearly different. A two-person recording cannot keep
    /// Speaker 3 and Speaker 4. `numClusters` stays automatic.
    static func boundExtraClusters(
        _ spans: [TaktTimedSpeaker],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [TaktTimedSpeaker] {
        let clusters = Array(Set(spans.map(\.clusterID)))
        guard clusters.count > 1, !samples.isEmpty, sampleRate > 0 else { return spans }

        var prints: [String: TaktVoicePrint] = [:]
        var duration: [String: TimeInterval] = [:]
        for cluster in clusters {
            duration[cluster] = spans.filter { $0.clusterID == cluster }.reduce(0) { $0 + max(0, $1.end - $1.start) }
            let clip = clip(for: cluster, spans: spans, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
            if let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable {
                prints[cluster] = print
            }
        }

        let ranked = clusters.sorted { (duration[$0] ?? 0) > (duration[$1] ?? 0) }
        var kept: [String] = []
        var remap: [String: String] = [:]
        for cluster in ranked {
            if kept.isEmpty {
                kept.append(cluster)
                remap[cluster] = cluster
                continue
            }
            if let print = prints[cluster] {
                var closest: (id: String, distance: Double)?
                for stable in kept {
                    guard let other = prints[stable] else { continue }
                    let distance = print.distance(to: other)
                    if closest == nil || distance < closest!.distance {
                        closest = (stable, distance)
                    }
                    if print.matches(other) {
                        closest = (stable, distance)
                        break
                    }
                }
                if let closest,
                   let host = prints[closest.id],
                   !print.isClearlyDifferent(from: host) {
                    remap[cluster] = closest.id
                    continue
                }
                kept.append(cluster)
                remap[cluster] = cluster
            } else if let host = kept.first {
                // An unusable extra print is not a new person.
                remap[cluster] = host
            } else {
                kept.append(cluster)
                remap[cluster] = cluster
            }
        }

        return spans.map { span in
            var next = span
            next.clusterID = remap[span.clusterID] ?? span.clusterID
            return next
        }
    }

    /// Prints for clusters that have usable audio in `samples`.
    static func prints(
        for spans: [TaktTimedSpeaker],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [String: TaktVoicePrint] {
        var result: [String: TaktVoicePrint] = [:]
        for cluster in Set(spans.map(\.clusterID)) {
            let clip = clip(for: cluster, spans: spans, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
            if let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable {
                result[cluster] = print
            }
        }
        return result
    }

    /// A returning voice keeps its earlier cluster id even when the windows did
    /// not overlap. The gallery holds prints from the whole meeting.
    static func remapReturningVoices(
        _ spans: [TaktTimedSpeaker],
        gallery: inout [String: TaktVoicePrint],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [TaktTimedSpeaker] {
        guard !spans.isEmpty else { return spans }
        let current = prints(for: spans, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
        var remap: [String: String] = [:]
        for cluster in Set(spans.map(\.clusterID)) {
            if gallery[cluster] != nil {
                remap[cluster] = cluster
                continue
            }
            guard let print = current[cluster] else {
                remap[cluster] = cluster
                continue
            }
            var best: (id: String, distance: Double)?
            for (known, other) in gallery {
                let distance = print.distance(to: other)
                if print.matches(other) || !print.isClearlyDifferent(from: other) {
                    if best == nil || distance < best!.distance {
                        best = (known, distance)
                    }
                }
            }
            remap[cluster] = best?.id ?? cluster
        }
        let remapped = spans.map { span in
            var next = span
            next.clusterID = remap[span.clusterID] ?? span.clusterID
            return next
        }
        let updated = prints(for: remapped, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
        for (cluster, print) in updated {
            if let existing = gallery[cluster] {
                gallery[cluster] = blend(existing, print)
            } else {
                gallery[cluster] = print
            }
        }
        return remapped
    }

    /// When diarization did not run, line voice prints still separate two people.
    /// A pause does not mint Speaker 3.
    static func labelLinesByVoice(
        _ lines: [TaktTranscriptLine],
        samples: [Float],
        meetingStartedAt: Date,
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [TaktTranscriptLine] {
        guard !lines.isEmpty, !samples.isEmpty, sampleRate > 0 else { return lines }
        var gallery: [(index: Int, print: TaktVoicePrint)] = []
        var previous = 1
        return lines.map { line in
            var next = line
            if line.overlap {
                return next
            }
            let start = line.spokenAt.timeIntervalSince(meetingStartedAt) - sampleStart
            let end = (line.spokenUntil ?? line.spokenAt).timeIntervalSince(meetingStartedAt) - sampleStart
            let clip = clip(samples: samples, sampleRate: sampleRate, start: start, end: max(end, start + 0.35))
            guard let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable else {
                next.speakerIndex = previous
                return next
            }
            var chosen: Int?
            var bestDistance = Double.greatestFiniteMagnitude
            for entry in gallery {
                let distance = print.distance(to: entry.print)
                if print.matches(entry.print) || !print.isClearlyDifferent(from: entry.print) {
                    if distance < bestDistance {
                        bestDistance = distance
                        chosen = entry.index
                    }
                }
            }
            if let chosen {
                next.speakerIndex = chosen
                if let slot = gallery.firstIndex(where: { $0.index == chosen }) {
                    gallery[slot].print = blend(gallery[slot].print, print)
                }
            } else {
                let index = gallery.count + 1
                gallery.append((index, print))
                next.speakerIndex = index
            }
            previous = next.speakerIndex ?? previous
            return next
        }
    }

    /// Moves a line onto the speaker whose voice print matches it when the
    /// diarizer put that line on a clearly different voice.
    static func confirmLineSpeakers(
        _ lines: [TaktTranscriptLine],
        samples: [Float],
        meetingStartedAt: Date,
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [TaktTranscriptLine] {
        guard !lines.isEmpty, !samples.isEmpty, sampleRate > 0 else { return lines }
        var gallery: [Int: TaktVoicePrint] = [:]
        var prints: [UUID: TaktVoicePrint] = [:]
        for line in lines {
            guard let index = line.speakerIndex, index > 0, !line.overlap else { continue }
            let start = line.spokenAt.timeIntervalSince(meetingStartedAt) - sampleStart
            let end = (line.spokenUntil ?? line.spokenAt).timeIntervalSince(meetingStartedAt) - sampleStart
            let clip = clip(samples: samples, sampleRate: sampleRate, start: start, end: max(end, start + 0.35))
            guard let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable else { continue }
            prints[line.id] = print
        }
        let speakerIDs = Set(lines.compactMap(\.speakerIndex))
        for index in speakerIDs {
            let candidates = lines.compactMap { line -> TaktVoicePrint? in
                guard line.speakerIndex == index else { return nil }
                return prints[line.id]
            }
            guard let seed = candidates.max(by: { left, right in
                let leftScore = candidates.filter { left.matches($0) || !left.isClearlyDifferent(from: $0) }.count
                let rightScore = candidates.filter { right.matches($0) || !right.isClearlyDifferent(from: $0) }.count
                return leftScore < rightScore
            }) else { continue }
            var print = seed
            for candidate in candidates where candidate.matches(seed) || !candidate.isClearlyDifferent(from: seed) {
                print = blend(print, candidate)
            }
            gallery[index] = print
        }
        guard gallery.count >= 2 else { return lines }
        return lines.map { line in
            guard let assigned = line.speakerIndex,
                  let print = prints[line.id],
                  let host = gallery[assigned],
                  print.isClearlyDifferent(from: host) else { return line }
            var best: (index: Int, distance: Double)?
            for (index, other) in gallery where index != assigned {
                guard print.matches(other) else { continue }
                let distance = print.distance(to: other)
                if best == nil || distance < best!.distance {
                    best = (index, distance)
                }
            }
            guard let best else { return line }
            var next = line
            next.speakerIndex = best.index
            return next
        }
    }

    /// Collapses speaker numbers whose line audio is the same voice. A pause or
    /// a missed diarizer span must not leave a two-person meeting on Speaker 11.
    static func stabilizeLines(
        _ lines: [TaktTranscriptLine],
        samples: [Float],
        meetingStartedAt: Date,
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0
    ) -> [TaktTranscriptLine] {
        guard !lines.isEmpty, !samples.isEmpty, sampleRate > 0 else { return lines }
        var prints: [Int: TaktVoicePrint] = [:]
        for line in lines {
            guard let index = line.speakerIndex, index > 0, !line.overlap else { continue }
            let start = line.spokenAt.timeIntervalSince(meetingStartedAt) - sampleStart
            let end = (line.spokenUntil ?? line.spokenAt).timeIntervalSince(meetingStartedAt) - sampleStart
            let clip = clip(samples: samples, sampleRate: sampleRate, start: start, end: max(end, start + 0.35))
            guard let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable else { continue }
            if let existing = prints[index] {
                prints[index] = blend(existing, print)
            } else {
                prints[index] = print
            }
        }
        let ids = prints.keys.sorted()
        guard ids.count >= 2 else { return lines }

        var parent: [Int: Int] = [:]
        for id in ids { parent[id] = id }
        func root(_ id: Int) -> Int {
            var current = id
            while let next = parent[current], next != current { current = next }
            return current
        }
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                guard let left = prints[ids[i]], let right = prints[ids[j]] else { continue }
                if left.matches(right) || !left.isClearlyDifferent(from: right) {
                    let a = root(ids[i])
                    let b = root(ids[j])
                    if a != b { parent[max(a, b)] = min(a, b) }
                }
            }
        }

        var renumber: [Int: Int] = [:]
        var nextIndex = 1
        return lines.map { line in
            guard let index = line.speakerIndex, index > 0 else { return line }
            let merged = prints[index] == nil ? index : root(index)
            if renumber[merged] == nil {
                renumber[merged] = nextIndex
                nextIndex += 1
            }
            var next = line
            next.speakerIndex = renumber[merged]
            return next
        }
    }

    static func blend(_ left: TaktVoicePrint, _ right: TaktVoicePrint) -> TaktVoicePrint {
        TaktVoicePrint(
            f0: (left.f0 + right.f0) / 2,
            f0Spread: max(left.f0Spread, right.f0Spread),
            centroid: (left.centroid + right.centroid) / 2,
            harmonicity: (left.harmonicity + right.harmonicity) / 2,
            energy: (left.energy + right.energy) / 2,
            lowBand: (left.lowBand + right.lowBand) / 2,
            midBand: (left.midBand + right.midBand) / 2,
            highBand: (left.highBand + right.highBand) / 2,
            zeroCrossing: (left.zeroCrossing + right.zeroCrossing) / 2
        )
    }

    private static func clip(
        samples: [Float],
        sampleRate: Double,
        start: TimeInterval,
        end: TimeInterval
    ) -> [Float] {
        let startIndex = max(0, Int((start * sampleRate).rounded(.down)))
        let endIndex = min(samples.count, Int((end * sampleRate).rounded(.up)))
        guard startIndex < endIndex, startIndex < samples.count else { return [] }
        return Array(samples[startIndex..<endIndex])
    }

    /// Distance above the match threshold that still counts as the same person
    /// when clustering minted an extra id. A clearly different voice stays.
    static let clearlyDifferentDistance = 0.34

    private static func clip(
        for cluster: String,
        spans: [TaktTimedSpeaker],
        samples: [Float],
        sampleRate: Double,
        sampleStart: TimeInterval
    ) -> [Float] {
        var collected: [Float] = []
        collected.reserveCapacity(Int(sampleRate * 2))
        for span in spans where span.clusterID == cluster {
            let localStart = span.start - sampleStart
            let localEnd = span.end - sampleStart
            guard localEnd > 0, localStart < Double(samples.count) / sampleRate else { continue }
            let start = max(0, Int((localStart * sampleRate).rounded(.down)))
            let end = min(samples.count, Int((localEnd * sampleRate).rounded(.up)))
            guard start < end, start < samples.count else { continue }
            collected.append(contentsOf: samples[start..<end])
            if collected.count >= Int(sampleRate * 3) { break }
        }
        return collected
    }
}

/// Maps Apple's on-device sound identifiers onto Takt's heard-sound labels.
enum TaktSoundIdentifierMap {
    static func sound(for identifier: String) -> TaktHeardSound? {
        let key = identifier.lowercased()
        if key.contains("laugh") { return .laughter }
        if key.contains("cough") { return .cough }
        if key.contains("scream") || key.contains("shout") { return .scream }
        if key.contains("cry") || key.contains("sob") { return .cry }
        if key.contains("sneeze") { return .sneeze }
        if key.contains("sigh") { return .sigh }
        if key.contains("gasp") { return .gasp }
        if key.contains("applause") || key.contains("clap") { return .applause }
        if key.contains("throat") { return .throatClear }
        if key.contains("whisper") { return .whisper }
        if key.contains("music") || key.contains("singing") || key.contains("musical") { return .music }
        if key.contains("speech") || key.contains("conversation") || key.contains("narration") {
            return .voice
        }
        return nil
    }
}
