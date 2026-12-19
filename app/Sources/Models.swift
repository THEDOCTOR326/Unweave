import Foundation
import SwiftUI

// MARK: - Stem kinds

enum StemKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case original
    case vocals, leadVocals = "lead_vocals", backingVocals = "backing_vocals"
    case maleVocals = "male_vocals", femaleVocals = "female_vocals"
    case instrumental
    case drums, kick, snare, toms, hihat, cymbals, drumsRest = "drums_rest"
    case bass, guitar, piano, winds, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original"
        case .vocals: return "Vocals"
        case .leadVocals: return "Lead vocals"
        case .backingVocals: return "Backing vocals"
        case .maleVocals: return "Male voice"
        case .femaleVocals: return "Female voice"
        case .instrumental: return "Instrumental"
        case .drums: return "Drums"
        case .kick: return "Kick"
        case .snare: return "Snare"
        case .toms: return "Toms"
        case .hihat: return "Hi-hat"
        case .cymbals: return "Cymbals"
        case .drumsRest: return "Drums (rest)"
        case .bass: return "Bass"
        case .guitar: return "Guitar"
        case .piano: return "Piano"
        case .winds: return "Winds"
        case .other: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .original: return "waveform"
        case .vocals, .leadVocals, .backingVocals, .maleVocals, .femaleVocals: return "music.mic"
        case .instrumental: return "music.note.list"
        case .drums, .kick, .snare, .toms, .hihat, .cymbals, .drumsRest: return "circle.circle"
        case .bass: return "guitars"
        case .guitar: return "guitars.fill"
        case .piano: return "pianokeys"
        case .winds: return "wind"
        case .other: return "sparkles"
        }
    }

    var color: Color { Theme.stemColor(self) }

    /// Display / mixer order.
    static let order: [StemKind] = [.original, .vocals, .leadVocals, .backingVocals, .maleVocals, .femaleVocals,
                                    .instrumental, .drums, .kick, .snare, .toms, .hihat, .cymbals, .drumsRest,
                                    .bass, .guitar, .piano, .winds, .other]
    var sortIndex: Int { StemKind.order.firstIndex(of: self) ?? 99 }

    var isVocal: Bool { [.vocals, .leadVocals, .backingVocals, .maleVocals, .femaleVocals].contains(self) }
    var isDrum: Bool { [.drums, .kick, .snare, .toms, .hihat, .cymbals, .drumsRest].contains(self) }
}

enum SeparationQuality: String, Codable, CaseIterable, Identifiable {
    case standard, hifi
    var id: String { rawValue }
    var title: String { self == .standard ? "Quick" : "Studio" }
    var detail: String {
        self == .standard ? "Fast, good for practice." : "Slower, cleanest parts. Best models available."
    }
}

// MARK: - Song

enum SongStatus: String, Codable {
    case importing, queued, separating, analyzing, ready, failed, cancelled
    var isBusy: Bool { [.importing, .queued, .separating, .analyzing].contains(self) }
}

struct StemMix: Codable, Hashable {
    var volume: Double = 1.0
    var pan: Double = 0
    var mute = false
    var solo = false
    var cue: Bool? = nil        // heard only on the cue feed (when one is routed)
    var cueOnly: Bool { cue ?? false }
}

struct LoopRegion: Codable, Hashable {
    var start: Double
    var end: Double
}

struct PracticeSettings: Codable, Hashable {
    var semitones: Int = 0
    var cents: Int = 0
    var speed: Double = 1.0
    var loop: LoopRegion? = nil
    var loopOn = false
    var loopGapBeats: Int = 0
    var trainerOn = false
    var trainerStep: Double = 0.05
    var trainerTarget: Double = 1.0
    var countInBars: Int = 0
    var clickOn = false
    var clickVolume: Double = 0.7
    var clickOffsetMs: Double = 0
    var masterVolume: Double = 1.0
}

struct Marker: Codable, Hashable, Identifiable {
    var id = UUID()
    var time: Double
    var label: String
}

struct SeparationState: Codable, Hashable {
    var quality: SeparationQuality = .standard
    var requested: [StemKind] = []
    var leaves: [StemKind] = []
}

struct Song: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var artist: String = ""
    var sourceFilename: String
    var importedAt: Date = Date()
    var duration: Double = 0
    var status: SongStatus = .importing
    var stage: String? = nil
    var progress: Double = 0
    var error: String? = nil
    var separation = SeparationState()
    var mix: [String: StemMix] = [:]
    var practice = PracticeSettings()
    var markers: [Marker] = []
    var chordEdits: [String: String] = [:]   // chord index -> label override
    var sectionEdits: [String: String] = [:] // section index -> label override
    var bpmOverride: Double? = nil
    var lyricsStatus: String? = nil          // nil | running | done | failed
    var cleanups: [String: [String]]? = nil  // part -> clean-ups applied ("reverb", "noise", "crowd"); optional so older song files still load

    func mixFor(_ kind: StemKind) -> StemMix { mix[kind.rawValue] ?? StemMix() }
}

// MARK: - Analysis (written by the engine)

struct ChordSpan: Codable, Hashable {
    var start: Double
    var end: Double
    var label: String
    var root: Int?
    var quality: String?
}

struct SectionSpan: Codable, Hashable {
    var start: Double
    var end: Double
    var label: String
}

struct KeyInfo: Codable, Hashable {
    var tonic: String
    var root: Int
    var mode: String
    var confidence: Double
    var display: String { "\(tonic) \(mode == "major" ? "major" : "minor")" }
}

struct Analysis: Codable, Hashable {
    var duration: Double
    var bpm: Double
    var beatsPerBar: Int
    var beats: [Double]
    var downbeats: [Double]
    var key: KeyInfo
    var chords: [ChordSpan]
    var sections: [SectionSpan]
}

struct LyricWord: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

struct LyricLine: Codable, Hashable, Identifiable {
    var id: Double { start }
    var start: Double
    var end: Double
    var text: String
    var words: [LyricWord]
}

struct Lyrics: Codable, Hashable {
    var language: String?
    var edited: Bool?
    var lines: [LyricLine]
}

struct StemManifest: Codable {
    var quality: String
    var leaves: [String]
}

// MARK: - Setlists

struct Setlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var songIDs: [UUID] = []
    var notes: String = ""
}

// MARK: - Presets

struct SeparationPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let stems: [StemKind]

    static let all: [SeparationPreset] = [
        .init(id: "two", title: "Vocals & instrumental", detail: "Karaoke and backing tracks",
              stems: [.vocals, .instrumental]),
        .init(id: "four", title: "4 parts", detail: "Vocals, drums, bass, other",
              stems: [.vocals, .drums, .bass, .other]),
        .init(id: "six", title: "6 parts", detail: "Adds guitar and piano",
              stems: [.vocals, .drums, .bass, .guitar, .piano, .other]),
        .init(id: "band", title: "Full band", detail: "Lead + backing vocals, drum kit, winds",
              stems: [.leadVocals, .backingVocals, .kick, .snare, .toms, .hihat, .cymbals, .drumsRest,
                      .bass, .guitar, .piano, .winds, .other]),
    ]
}
