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
        if pitchLooksLikeSameVoice(other) {
            return distance(to: other) <= threshold + 0.06
        }
        return false
    }

    /// Same person, even after a pitch jump or an octave error in tracking.
    /// A real second speaker still has to clear both pitch and spectrum.
    func pitchLooksLikeSameVoice(_ other: TaktVoicePrint) -> Bool {
        let raw = abs(f0 - other.f0)
        if raw <= 52 { return true }
        let ratio = max(f0, other.f0) / max(min(f0, other.f0), 1)
        let octave = abs(ratio - 2) < 0.14
        guard octave else { return false }
        return abs(centroid - other.centroid) <= 420
            && abs(lowBand - other.lowBand) <= 0.18
            && abs(highBand - other.highBand) <= 0.18
    }

    /// True only when this print is far enough from `other` to be a new person.
    func isClearlyDifferent(from other: TaktVoicePrint) -> Bool {
        guard isUsable, other.isUsable else { return false }
        if matches(other) { return false }
        if pitchLooksLikeSameVoice(other), distance(to: other) <= 0.34 { return false }
        let raw = abs(f0 - other.f0)
        return raw > 55 || distance(to: other) > 0.28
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
        if looksLikeOverlap(frames) { return .voice }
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

    /// Strong autocorrelation peaks in the speaking range. A second peak that is
    /// not a harmonic of the first is evidence that two voices are talking together.
    static func pitchPeaks(_ samples: [Float], limit: Int = 2) -> [(f0: Double, strength: Double)] {
        let minLag = Int(sampleRate / 500)
        let maxLag = min(samples.count / 2, Int(sampleRate / 70))
        guard maxLag > minLag + 2, limit > 0 else { return [] }

        var energy = 0.0
        for sample in samples {
            energy += Double(sample) * Double(sample)
        }
        guard energy > 1e-8 else { return [] }

        var correlations = Array(repeating: 0.0, count: maxLag + 1)
        for lag in minLag...maxLag {
            var corr = 0.0
            let span = samples.count - lag
            for index in 0..<span {
                corr += Double(samples[index]) * Double(samples[index + lag])
            }
            correlations[lag] = corr / energy
        }

        var candidates: [(lag: Int, strength: Double)] = []
        for lag in (minLag + 1)..<maxLag {
            let strength = correlations[lag]
            if strength >= 0.22,
               strength >= correlations[lag - 1],
               strength >= correlations[lag + 1] {
                candidates.append((lag, strength))
            }
        }
        candidates.sort { $0.strength > $1.strength }

        var peaks: [(f0: Double, strength: Double)] = []
        for candidate in candidates {
            let f0 = sampleRate / Double(candidate.lag)
            let harmonic = peaks.contains { peak in
                let ratio = max(f0, peak.f0) / max(min(f0, peak.f0), 1)
                return abs(ratio - ratio.rounded()) < 0.12
            }
            if harmonic { continue }
            peaks.append((f0, candidate.strength))
            if peaks.count == limit { break }
        }
        return peaks
    }

    static func looksLikeOverlap(_ frames: [TaktVoiceFrame]) -> Bool {
        let voiced = frames.filter { $0.rms >= voiceRMS }
        guard voiced.count >= 4 else { return false }
        // Frame-level pitchPeaks needs the original samples; callers that only
        // have frames use the stored f0 spread as a coarse cue, then confirm
        // with `TaktOverlapSense` on the recording.
        let f0s = voiced.compactMap(\.f0)
        guard f0s.count >= 4, let mid = median(f0s) else { return false }
        let low = f0s.filter { $0 < mid - 28 }.count
        let high = f0s.filter { $0 > mid + 28 }.count
        return low >= 2 && high >= 2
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
        let speech = frames.filter {
            $0.rms >= voiceRMS
                && $0.harmonicity >= 0.3
                && ($0.f0 ?? 0) >= 70
                && ($0.f0 ?? 0) <= 420
                && $0.zeroCrossing < 0.22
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
        let modulation = coefficientOfVariation(frames.map(\.rms))
        // Real laughter is pulsed. A clean laugh tone can have a low zero-crossing
        // rate, so modulation carries the decision when ZCR is modest.
        let pulsed = modulation >= 0.28
        let noisy = meanZCR > 0.06
        return (pulsed || noisy) && harmonic > 0.15 && harmonic < 0.72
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

/// Stable anonymous speakers for one meeting. A returning voice keeps its
/// Speaker N label instead of becoming Speaker 3 or Speaker 4.
struct TaktSpeakerGallery: Equatable, Sendable {
    private var prints: [Int: TaktVoicePrint] = [:]
    private var nextIndex = 1

    var speakerCount: Int { prints.count }

    var maxIndex: Int { prints.keys.max() ?? 0 }

    mutating func reset() {
        prints = [:]
        nextIndex = 1
    }

    /// Best gallery speaker for this print, without minting a new person.
    func match(_ print: TaktVoicePrint) -> Int? {
        guard print.isUsable else { return nil }
        var bestIndex: Int?
        var bestDistance = Double.greatestFiniteMagnitude
        for (index, known) in prints {
            let distance = print.distance(to: known)
            if print.matches(known), distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// Closest gallery speaker, even when the print drifted.
    func nearest(_ print: TaktVoicePrint) -> (index: Int, distance: Double)? {
        guard print.isUsable else { return nil }
        var best: (index: Int, distance: Double)?
        for (index, known) in prints {
            let distance = print.distance(to: known)
            if best == nil || distance < best!.distance {
                best = (index, distance)
            }
        }
        return best
    }

    mutating func identify(_ print: TaktVoicePrint) -> Int? {
        guard print.isUsable else { return nil }
        if let bestIndex = match(print) {
            prints[bestIndex] = blend(prints[bestIndex] ?? print, with: print)
            return bestIndex
        }
        // A drifted print of someone who already spoke is not a new person.
        if let nearest = nearest(print),
           let known = prints[nearest.index],
           !print.isClearlyDifferent(from: known) {
            prints[nearest.index] = blend(known, with: print)
            return nearest.index
        }
        let assigned = nextIndex
        prints[assigned] = print
        nextIndex += 1
        return assigned
    }

    /// Keep a Speaker N that diarization already chose, and store its print.
    mutating func adopt(_ print: TaktVoicePrint, as index: Int) {
        guard index > 0, print.isUsable else { return }
        if let current = prints[index] {
            prints[index] = blend(current, with: print)
        } else {
            prints[index] = print
        }
        nextIndex = max(nextIndex, index + 1)
    }

    private func blend(_ current: TaktVoicePrint, with incoming: TaktVoicePrint) -> TaktVoicePrint {
        TaktVoicePrint(
            f0: (current.f0 * 0.7) + (incoming.f0 * 0.3),
            f0Spread: max(current.f0Spread, incoming.f0Spread),
            centroid: (current.centroid * 0.7) + (incoming.centroid * 0.3),
            harmonicity: (current.harmonicity * 0.7) + (incoming.harmonicity * 0.3),
            energy: (current.energy * 0.7) + (incoming.energy * 0.3),
            lowBand: (current.lowBand * 0.7) + (incoming.lowBand * 0.3),
            midBand: (current.midBand * 0.7) + (incoming.midBand * 0.3),
            highBand: (current.highBand * 0.7) + (incoming.highBand * 0.3),
            zeroCrossing: (current.zeroCrossing * 0.7) + (incoming.zeroCrossing * 0.3)
        )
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
        guard prints.count >= 2 else { return spans }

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

        return spans.map { span in
            var next = span
            if prints[span.clusterID] != nil {
                next.clusterID = root(span.clusterID)
            }
            return next
        }
    }

    /// Labels pause-mode lines from the recording. Same voice stays one speaker.
    static func assignSpeakers(
        _ lines: [TaktTranscriptLine],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        meetingStartedAt: Date
    ) -> [TaktTranscriptLine] {
        guard !lines.isEmpty, !samples.isEmpty, sampleRate > 0 else { return lines }
        var prints: [UUID: TaktVoicePrint] = [:]
        for line in lines where !line.overlap {
            let clip = clip(for: line, samples: samples, sampleRate: sampleRate, meetingStartedAt: meetingStartedAt)
            if let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable {
                prints[line.id] = print
            }
        }
        guard prints.count >= 2 else { return lines }

        var parent: [UUID: UUID] = [:]
        for id in prints.keys { parent[id] = id }

        func root(_ id: UUID) -> UUID {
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
                    if a != b { parent[b] = a }
                }
            }
        }

        var indexByRoot: [UUID: Int] = [:]
        var nextIndex = 1
        var labeled = lines
        for index in labeled.indices {
            guard prints[labeled[index].id] != nil else { continue }
            let rootID = root(labeled[index].id)
            if indexByRoot[rootID] == nil {
                indexByRoot[rootID] = nextIndex
                nextIndex += 1
            }
            labeled[index].speakerIndex = indexByRoot[rootID]
        }
        for index in labeled.indices where prints[labeled[index].id] == nil && !labeled[index].overlap {
            if let neighbor = nearestSpeaker(around: index, in: labeled) {
                labeled[index].speakerIndex = neighbor
            }
        }
        return labeled
    }

    /// Clusters every usable line print, then maps those voices onto Speaker N.
    /// Back-and-forth turns from the same person stay one speaker.
    static func stabilize(
        _ lines: [TaktTranscriptLine],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0,
        meetingStartedAt: Date,
        gallery: inout TaktSpeakerGallery
    ) -> [TaktTranscriptLine] {
        guard !samples.isEmpty else { return lines }
        var prints: [UUID: TaktVoicePrint] = [:]
        for line in lines where !line.overlap {
            let lineStart = max(0, line.spokenAt.timeIntervalSince(meetingStartedAt))
            if sampleStart > 0, lineStart + 0.2 < sampleStart { continue }
            let clip = clip(
                for: line,
                samples: samples,
                sampleRate: sampleRate,
                meetingStartedAt: meetingStartedAt,
                sampleStart: sampleStart
            )
            if let print = TaktVoiceAnalyzer.print(from: clip), print.isUsable {
                prints[line.id] = print
            }
        }

        var parent: [UUID: UUID] = [:]
        for id in prints.keys { parent[id] = id }
        func root(_ id: UUID) -> UUID {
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
                    if a != b { parent[b] = a }
                }
            }
        }

        var members: [UUID: [TaktVoicePrint]] = [:]
        var firstSeen: [UUID: Int] = [:]
        for (order, line) in lines.enumerated() {
            guard prints[line.id] != nil else { continue }
            let rootID = root(line.id)
            members[rootID, default: []].append(prints[line.id]!)
            if firstSeen[rootID] == nil { firstSeen[rootID] = order }
        }
        let orderedRoots = firstSeen.keys.sorted { (firstSeen[$0] ?? 0) < (firstSeen[$1] ?? 0) }
        var speakerByRoot: [UUID: Int] = [:]
        for rootID in orderedRoots {
            guard let centroid = centroid(of: members[rootID] ?? []) else { continue }
            if let matched = gallery.match(centroid) {
                gallery.adopt(centroid, as: matched)
                speakerByRoot[rootID] = matched
            } else if let speaker = gallery.identify(centroid) {
                speakerByRoot[rootID] = speaker
            }
        }

        var lastSpeaker = lines.first(where: { $0.speakerIndex != nil && !$0.overlap })?.speakerIndex
        return lines.map { line in
            var next = line
            if next.overlap { return next }
            if let speaker = speakerByRoot[root(line.id)], prints[line.id] != nil {
                next.speakerIndex = speaker
                lastSpeaker = speaker
                return next
            }
            let lineStart = max(0, next.spokenAt.timeIntervalSince(meetingStartedAt))
            let inWindow = sampleStart == 0 || lineStart + 0.2 >= sampleStart
            if !inWindow {
                if next.speakerIndex == nil {
                    next.speakerIndex = lastSpeaker ?? 1
                } else {
                    lastSpeaker = next.speakerIndex
                }
                return next
            }
            if next.speakerIndex == nil {
                next.speakerIndex = lastSpeaker ?? 1
            } else if gallery.speakerCount >= 2,
                      let speaker = next.speakerIndex,
                      speaker > max(gallery.maxIndex, 2) {
                next.speakerIndex = lastSpeaker ?? 1
            } else {
                lastSpeaker = next.speakerIndex
            }
            return next
        }
    }

    private static func centroid(of prints: [TaktVoicePrint]) -> TaktVoicePrint? {
        guard let first = prints.first else { return nil }
        guard prints.count > 1 else { return first }
        let count = Double(prints.count)
        return TaktVoicePrint(
            f0: prints.map(\.f0).reduce(0, +) / count,
            f0Spread: prints.map(\.f0Spread).max() ?? first.f0Spread,
            centroid: prints.map(\.centroid).reduce(0, +) / count,
            harmonicity: prints.map(\.harmonicity).reduce(0, +) / count,
            energy: prints.map(\.energy).reduce(0, +) / count,
            lowBand: prints.map(\.lowBand).reduce(0, +) / count,
            midBand: prints.map(\.midBand).reduce(0, +) / count,
            highBand: prints.map(\.highBand).reduce(0, +) / count,
            zeroCrossing: prints.map(\.zeroCrossing).reduce(0, +) / count
        )
    }

    /// Remaps diarization clusters onto the meeting gallery so a later window
    /// cannot mint Speaker 3 for a voice that already spoke.
    static func remapClusters(
        _ spans: [TaktTimedSpeaker],
        samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate,
        sampleStart: TimeInterval = 0,
        gallery: inout TaktSpeakerGallery
    ) -> [TaktTimedSpeaker] {
        let unified = unify(spans, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
        var firstStart: [String: TimeInterval] = [:]
        for span in unified {
            if firstStart[span.clusterID] == nil {
                firstStart[span.clusterID] = span.start
            }
        }
        let clusters = firstStart.keys.sorted { lhs, rhs in
            let left = firstStart[lhs] ?? 0
            let right = firstStart[rhs] ?? 0
            if left != right { return left < right }
            return lhs < rhs
        }
        var clusterToSpeaker: [String: String] = [:]
        for cluster in clusters {
            let clip = clip(for: cluster, spans: unified, samples: samples, sampleRate: sampleRate, sampleStart: sampleStart)
            let print = TaktVoiceAnalyzer.print(from: clip)
            if let stable = TaktSpeakerTurns.stableSpeakerIndex(from: cluster) {
                if let print, let matched = gallery.match(print) {
                    gallery.adopt(print, as: matched)
                    clusterToSpeaker[cluster] = "speaker-\(matched)"
                } else if let print, gallery.speakerCount == 0 || stable <= gallery.maxIndex {
                    gallery.adopt(print, as: stable)
                    clusterToSpeaker[cluster] = "speaker-\(stable)"
                } else if let print, let speaker = gallery.identify(print) {
                    clusterToSpeaker[cluster] = "speaker-\(speaker)"
                } else if stable <= max(gallery.maxIndex, 0) {
                    clusterToSpeaker[cluster] = "speaker-\(stable)"
                } else if gallery.speakerCount >= 2 {
                    clusterToSpeaker[cluster] = "speaker-\(max(gallery.maxIndex, 1))"
                }
            } else if let print, let speaker = gallery.identify(print) {
                clusterToSpeaker[cluster] = "speaker-\(speaker)"
            } else if gallery.speakerCount >= 2 {
                // No usable print: keep the last known gallery speaker rather
                // than minting Speaker 3 or Speaker 4 for a two-person talk.
                clusterToSpeaker[cluster] = "speaker-\(max(gallery.maxIndex, 1))"
            }
        }
        return unified.map { span in
            var next = span
            if let mapped = clusterToSpeaker[span.clusterID] {
                next.clusterID = mapped
            }
            return next
        }
    }

    private static func nearestSpeaker(around index: Int, in lines: [TaktTranscriptLine]) -> Int? {
        var distance = 1
        while index - distance >= 0 || index + distance < lines.count {
            if index - distance >= 0, let speaker = lines[index - distance].speakerIndex, !lines[index - distance].overlap {
                return speaker
            }
            if index + distance < lines.count, let speaker = lines[index + distance].speakerIndex, !lines[index + distance].overlap {
                return speaker
            }
            distance += 1
        }
        return lines.first(where: { $0.speakerIndex != nil })?.speakerIndex
    }

    private static func clip(
        for line: TaktTranscriptLine,
        samples: [Float],
        sampleRate: Double,
        meetingStartedAt: Date,
        sampleStart: TimeInterval = 0
    ) -> [Float] {
        let startTime = max(0, line.spokenAt.timeIntervalSince(meetingStartedAt)) - sampleStart
        var endTime = max(startTime, (line.spokenUntil ?? line.spokenAt).timeIntervalSince(meetingStartedAt) - sampleStart)
        if endTime - startTime < 0.35 {
            let words = max(1, line.text.split { $0.isWhitespace || $0.isNewline }.count)
            endTime = startTime + max(0.45, Double(words) * 0.28)
        }
        let start = max(0, Int((startTime * sampleRate).rounded(.down)))
        let end = min(samples.count, Int((endTime * sampleRate).rounded(.up)))
        guard start < end, start < samples.count else { return [] }
        return Array(samples[start..<end])
    }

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

/// Finds moments where two voices occupy the same audio.
enum TaktOverlapSense {
    static func spans(
        in samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate
    ) -> [(start: TimeInterval, end: TimeInterval)] {
        let window = Int(sampleRate * 0.36)
        let hop = Int(sampleRate * 0.18)
        guard samples.count >= window else { return [] }
        var spans: [(start: TimeInterval, end: TimeInterval)] = []
        var start = 0
        while start + window <= samples.count {
            let slice = Array(samples[start..<(start + window)])
            if isOverlap(slice) {
                let from = Double(start) / sampleRate
                let to = Double(start + window) / sampleRate
                if let last = spans.last, from <= last.end + 0.08 {
                    spans[spans.count - 1].end = to
                } else {
                    spans.append((from, to))
                }
            }
            start += hop
        }
        return spans
    }

    static func isOverlap(_ samples: [Float]) -> Bool {
        let peaks = TaktVoiceAnalyzer.pitchPeaks(samples, limit: 2)
        guard peaks.count >= 2 else { return false }
        let gap = abs(peaks[0].f0 - peaks[1].f0)
        return gap >= 35 && peaks[1].strength >= 0.24
    }

    static func covers(
        start: TimeInterval,
        end: TimeInterval,
        spans: [(start: TimeInterval, end: TimeInterval)]
    ) -> Bool {
        let probeStart = start
        let probeEnd = max(end, start + 0.2)
        return spans.contains { span in
            min(probeEnd, span.end) - max(probeStart, span.start) >= 0.12
        }
    }
}

/// Re-reads a finished recording for laughter, coughs, and other reactions.
/// Live sense can miss a short burst; Stop still stores it on the meeting.
enum TaktMeetingSoundScan {
    static func events(
        in samples: [Float],
        sampleRate: Double = TaktVoiceAnalyzer.sampleRate
    ) -> [TaktCapturedSound] {
        let window = Int(sampleRate * 0.7)
        let hop = Int(sampleRate * 0.28)
        guard samples.count >= TaktVoiceAnalyzer.frameLength else { return [] }
        var events: [TaktCapturedSound] = []
        var start = 0
        while start + TaktVoiceAnalyzer.frameLength <= samples.count {
            let end = min(samples.count, start + window)
            let slice = Array(samples[start..<end])
            if let kind = TaktVoiceAnalyzer.reading(from: slice), kind != .voice {
                let startedAt = Double(start) / sampleRate
                let duration = Double(end - start) / sampleRate
                if let last = events.last, last.kind == kind, startedAt <= last.startedAt + last.duration + 0.45 {
                    events[events.count - 1].duration = max(last.duration, startedAt + duration - last.startedAt)
                    events[events.count - 1].confidence = max(last.confidence, 0.7)
                } else {
                    events.append(
                        TaktCapturedSound(
                            kind: kind,
                            startedAt: startedAt,
                            duration: duration,
                            confidence: 0.7
                        )
                    )
                }
            }
            if end == samples.count { break }
            start += hop
        }
        return events
    }

    static func merge(
        _ live: [TaktCapturedSound],
        _ scanned: [TaktCapturedSound]
    ) -> [TaktCapturedSound] {
        var merged = live
        for event in scanned {
            let already = merged.contains { existing in
                existing.kind == event.kind && abs(existing.startedAt - event.startedAt) < 0.9
            }
            if !already {
                merged.append(event)
            }
        }
        return merged.sorted { $0.startedAt < $1.startedAt }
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
