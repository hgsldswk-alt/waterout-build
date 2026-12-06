import Foundation


enum ToneWave: String, Codable, CaseIterable, Identifiable, Hashable {
    case sine, square, sawtooth, triangle
    var id: Self { self }
    var title: String { L.t("gen.wave.\(rawValue)") }

    func value(_ phase: Double) -> Double {
        switch self {
        case .sine: return sin(2 * .pi * phase)
        case .square: return phase < 0.5 ? 1 : -1
        case .sawtooth: return 2 * phase - 1
        case .triangle: return phase < 0.5 ? 4 * phase - 1 : 3 - 4 * phase
        }
    }

    var loudness: Double {
        switch self {
        case .sine: return 1
        case .square: return 0.45
        case .sawtooth: return 0.55
        case .triangle: return 0.9
        }
    }
}

enum ToneOutput: String, Codable, CaseIterable, Identifiable, Hashable {
    case both, left, right
    var id: Self { self }
    var title: String { L.t("gen.out.\(rawValue)") }
}

struct ToneSettings: Codable, Equatable, Hashable {
    static let lowest = 1.0
    static let highest = 20_000.0
    static let timers = [0, 10, 30, 60, 300, 600]
    static let maxGain = 0.3

    var frequency: Double = 440
    var waveform: ToneWave = .sine
    var output: ToneOutput = .both
    var volume: Double = 0.5
    var sweep = false
    var sweepStart: Double = 20
    var sweepEnd: Double = 20_000
    var sweepSeconds: Double = 10
    var timerSeconds = 0

    static func clamp(_ hz: Double) -> Double {
        guard hz.isFinite else { return 440 }
        return min(highest, max(lowest, (hz * 10).rounded() / 10))
    }

    var normalized: ToneSettings {
        var s = self
        s.frequency = Self.clamp(frequency)
        s.sweepStart = Self.clamp(sweepStart)
        s.sweepEnd = Self.clamp(sweepEnd)
        s.sweepSeconds = sweepSeconds.isFinite ? min(120, max(1, sweepSeconds.rounded())) : 10
        s.volume = volume.isFinite ? min(1, max(0, volume)) : 0.5
        if !Self.timers.contains(timerSeconds) { s.timerSeconds = 0 }
        return s
    }

    func frequency(at elapsed: Double) -> Double {
        guard sweep else { return frequency }
        let length = max(1, sweepSeconds)
        let progress = max(0, elapsed).truncatingRemainder(dividingBy: length) / length
        return sweepStart * pow(sweepEnd / sweepStart, progress)
    }

    var highestPlayed: Double { sweep ? max(sweepStart, sweepEnd) : frequency }
    var needsCaution: Bool { highestPlayed >= 8_000 || volume >= 0.8 }
}

struct ToneRenderer {
    private(set) var phase = 0.0
    private(set) var elapsed = 0.0

    mutating func next(_ settings: ToneSettings, rate: Double) -> (Float, Float) {
        let hz = settings.frequency(at: elapsed)
        let attack = min(1, elapsed / 0.05)
        let value = settings.waveform.value(phase) * settings.waveform.loudness * settings.volume * ToneSettings.maxGain * attack
        phase += hz / rate
        phase -= phase.rounded(.down)
        elapsed += 1 / rate
        let sample = Float(value)
        switch settings.output {
        case .both: return (sample, sample)
        case .left: return (sample, 0)
        case .right: return (0, sample)
        }
    }

    mutating func reset() { phase = 0; elapsed = 0 }
}

struct ToneFavorite: Codable, Equatable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var settings: ToneSettings
}

enum ToneCode {
    static let prefix = "TG1:"
    static let maxBytes = 600

    private struct Payload: Codable { var n: String; var s: ToneSettings }

    static func encode(_ favorite: ToneFavorite) -> String {
        guard let data = try? JSONEncoder().encode(Payload(n: String(favorite.name.prefix(40)), s: favorite.settings.normalized)) else { return "" }
        return prefix + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ raw: String) -> ToneFavorite? {
        guard raw.utf8.count <= maxBytes else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.range(of: prefix) else { return nil }
        let token = text[start.upperBound...].prefix { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
        }
        guard !token.isEmpty else { return nil }
        let padded = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - token.count % 4) % 4)
        guard let data = Data(base64Encoded: padded),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        let name = payload.n.trimmingCharacters(in: .whitespacesAndNewlines)
        return ToneFavorite(name: String(name.prefix(40)), settings: payload.s.normalized)
    }

    static func label(_ settings: ToneSettings) -> String {
        let hz = { (v: Double) in v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v) }
        return settings.sweep ? hz(settings.sweepStart) + "–" + hz(settings.sweepEnd) + " Hz" : hz(settings.frequency) + " Hz"
    }
}
