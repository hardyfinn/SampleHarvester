import Foundation

/// The rough sound families a hit gets sorted into.
public enum HitGroup: String, CaseIterable, Codable, Identifiable, Sendable {
    case kick, snare, hat, perc, tonal, vocal

    public var id: String { rawValue }

    /// Name shown in the app.
    public var title: String {
        switch self {
        case .kick: return "Kick"
        case .snare: return "Snare/Clap"
        case .hat: return "Hat/Metal"
        case .perc: return "Perc"
        case .tonal: return "Tonal"
        case .vocal: return "Vocal"
        }
    }

    /// First word of exported file names, e.g. "kick 01 Jam.wav".
    public var fileWord: String { rawValue }

    /// Folder the group's files are exported into.
    public var folderName: String { title.replacingOccurrences(of: "/", with: "-") }
}

/// Settings that decide what counts as a hit.
public struct HarvestSettings: Sendable, Equatable {
    /// Longest hit kept, in seconds.
    public var maxLength: Double = 3.0
    /// Shortest hit kept, in seconds.
    public var minLength: Double = 0.03
    /// Anything quieter than this (dBFS) counts as silence.
    public var silenceDb: Double = -45
    /// How long the silence after a hit must last, in seconds.
    public var tail: Double = 0.08
    /// Ignore the first part of every file, in seconds.
    public var skipFirst: Double = 0
    /// Silence needed before a hit, in seconds.
    public var minPreGap: Double = 0.01
    /// A hit's peak must be at least this far above the silence level, in dB.
    public var peakAbove: Double = 18

    public init() {}
}

/// Measurements used to sort and stack hits.
public struct Features: Sendable {
    public var duration: Double = 0
    public var centroid: Double = 0      // brightness, Hz
    public var flatness: Double = 0      // 0 = pure tone, 1 = white noise
    public var low: Double = 0           // share of energy below 150 Hz
    public var high: Double = 0          // share of energy above 5 kHz
    public var mid: Double = 0           // share of energy 300 Hz - 3 kHz
    public var attack: Double = 0        // seconds from start to peak
    public var decay: Double = 0         // seconds from peak to -20 dB
    public var harmonicity: Double = 0   // 0..1, how clearly pitched
    public var pitch: Double = 0         // Hz, 0 when unpitched
    public var pitchVariation: Double = 0 // semitones (vibrato, glides)
    public init() {}
}

/// One short sound found inside a source file.
public struct Hit: Identifiable, Sendable {
    public let id: UUID
    public var sourceIndex: Int
    public let sourceURL: URL
    /// First and last frame in the source file.
    public let start: Int64
    public let end: Int64
    public let sampleRate: Double
    public let peakDb: Double
    public let features: Features
    public var group: HitGroup
    /// Fingerprint used to find near-identical hits.
    public let descriptor: [Double]
    /// 48 points of waveform outline for drawing.
    public let thumb: [Float]

    public var duration: Double { Double(end - start) / sampleRate }
    public var startSeconds: Double { Double(start) / sampleRate }

    public init(id: UUID = UUID(), sourceIndex: Int, sourceURL: URL, start: Int64, end: Int64, sampleRate: Double,
                peakDb: Double, features: Features, group: HitGroup, descriptor: [Double], thumb: [Float]) {
        self.id = id; self.sourceIndex = sourceIndex; self.sourceURL = sourceURL
        self.start = start; self.end = end; self.sampleRate = sampleRate; self.peakDb = peakDb
        self.features = features; self.group = group; self.descriptor = descriptor; self.thumb = thumb
    }
}

/// Result of scanning one audio file.
public struct SourceAnalysis: Sendable {
    public let url: URL
    public let duration: Double
    /// Waveform outline of the whole file for the timeline.
    public let peaks: [Float]
    public var hits: [Hit]
}

/// A set of near-identical hits; `members[0]` is the best one.
public struct HitStack: Identifiable, Sendable {
    public var id: UUID { leadID }
    public let leadID: UUID
    public let group: HitGroup
    /// Pad number within its group (1, 2, 3...).
    public var number: Int
    /// Indexes into the hits array, best first.
    public var members: [Int]
    public var lead: Int { members[0] }
    public var title: String { "\(group.title.components(separatedBy: "/").first ?? group.title) \(String(format: "%02d", number))" }
}

public enum HarvestError: Error {
    case cannotRead
    case buffer
}
