import Foundation
import Observation

// MARK: Saved state

enum LabelMode: String, Codable, CaseIterable, Identifiable {
    case names = "Note names", intervals = "Intervals", degrees = "Scale degrees", none = "No labels"
    var id: String { rawValue }
}

enum Instrument: String, Codable, CaseIterable, Identifiable {
    case guitar = "Guitar", bass = "Bass"
    var id: String { rawValue }
}

struct GuitarSettings: Codable, Equatable {
    var instrument = Instrument.guitar
    var bassStrings = 4
    var tuning = Guitar.standard // the guitar's; bass uses Guitar.bassTuning(strings:)
    var leftHanded = false
    var frets = 15
    var labels = LabelMode.names
    var voice = GuitarSound.Voice.steel
    var bpm = 80.0
}

extension GuitarSettings {
    /// Settings saved before a field existed still load, with that field's default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        instrument = try c.decodeIfPresent(Instrument.self, forKey: .instrument) ?? instrument
        bassStrings = try c.decodeIfPresent(Int.self, forKey: .bassStrings) ?? bassStrings
        tuning = try c.decodeIfPresent(Guitar.Tuning.self, forKey: .tuning) ?? tuning
        leftHanded = try c.decodeIfPresent(Bool.self, forKey: .leftHanded) ?? leftHanded
        frets = try c.decodeIfPresent(Int.self, forKey: .frets) ?? frets
        labels = try c.decodeIfPresent(LabelMode.self, forKey: .labels) ?? labels
        voice = try c.decodeIfPresent(GuitarSound.Voice.self, forKey: .voice) ?? voice
        bpm = try c.decodeIfPresent(Double.self, forKey: .bpm) ?? bpm
    }
}

struct MapDot: Codable, Hashable {
    var string: Int
    var fret: Int
    var colour: Int
}

struct GuitarMap: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = "Untitled map"
    var dots: [MapDot] = []
    var muted: Set<Int> = []
    var vertical = false
    var lastFret = 12
    var labels = MapLabel.names
    var root = 0
    var tuning: Guitar.Tuning? = nil // what it was drawn on; nil for maps saved before maps kept one (guitar maps)

    enum MapLabel: String, Codable, CaseIterable, Identifiable {
        case names = "Note names", intervals = "Intervals", fingers = "Fingers", none = "No labels"
        var id: String { rawValue }
    }
}

struct DrillBest: Codable, Hashable {
    var score: Int
    var seconds: Double
}

struct GuitarProgress: Codable, Equatable {
    var days: Set<String> = []
    var drillBests: [String: DrillBest] = [:]
    var exerciseBests: [String: Int] = [:]
    var progressions: [Guitar.Progression] = []
    var maps: [GuitarMap] = []
    var favourites: [String] = []
    var recents: [String] = []

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func day(_ date: Date = Date()) -> String { dayFormat.string(from: date) }

    /// Days practised in a row, ending today or yesterday (a streak lasts until the end of the next day).
    static func streak(days: Set<String>, today: String) -> Int {
        guard var d = dayFormat.date(from: today) else { return 0 }
        let cal = Calendar(identifier: .gregorian)
        if !days.contains(day(d)) { d = cal.date(byAdding: .day, value: -1, to: d)! }
        var n = 0
        while days.contains(day(d)) { n += 1; d = cal.date(byAdding: .day, value: -1, to: d)! }
        return n
    }
}

private struct GuitarSaved: Codable {
    var settings = GuitarSettings()
    var progress = GuitarProgress()
}

// MARK: Drills

enum GuitarDrill {
    enum Kind: String, CaseIterable, Identifiable {
        case nameNote = "Name the Note", findNote = "Find the Note", stringDrill = "String Drill"
        var id: String { rawValue }
        var how: String {
            switch self {
            case .nameNote: return "A note lights up on the neck. Pick its name."
            case .findNote: return "Tap any place on the neck where the note is."
            case .stringDrill: return "Tap the note on the string shown."
            }
        }
    }

    struct Question: Hashable {
        let string: Int
        let fret: Int
        let pc: Int
        let choices: [Int] // for Name the Note
    }

    static let levels = [1: "Level 1: natural notes, frets 0-5", 2: "Level 2: every note, frets 0-12", 3: "Level 3: the whole neck"]
    static let rounds = 10

    static func maxFret(level: Int, frets: Int) -> Int { level == 1 ? 5 : (level == 2 ? min(12, frets) : frets) }

    static func question(_ kind: Kind, level: Int, tuning: Guitar.Tuning, frets: Int, using rng: inout some RandomNumberGenerator) -> Question {
        let top = maxFret(level: level, frets: frets)
        var spots: [(Int, Int)] = []
        for s in tuning.notes.indices { for f in 0...top where level > 1 || Guitar.letterPC.contains((tuning.notes[s] + f) % 12) { spots.append((s, f)) } }
        let (s, f) = spots.randomElement(using: &rng)!
        let pc = (tuning.notes[s] + f) % 12
        var choices = [pc]
        let pool = (level == 1 ? Guitar.letterPC : Array(0..<12)).filter { $0 != pc }.shuffled(using: &rng)
        choices += pool.prefix(3)
        return Question(string: s, fret: f, pc: pc, choices: choices.shuffled(using: &rng))
    }

    static func isRight(_ kind: Kind, _ q: Question, string: Int, fret: Int, tuning: Guitar.Tuning, level: Int, frets: Int) -> Bool {
        guard fret <= maxFret(level: level, frets: frets), (tuning.notes[string] + fret) % 12 == q.pc else { return false }
        return kind == .findNote || string == q.string
    }
}

// MARK: Exercises

struct GuitarExercise: Identifiable {
    let group: String
    let name: String
    let about: String
    let inKey: Bool
    let notes: (_ key: Int, _ tuning: Guitar.Tuning) -> [Guitar.FretNote]
    var id: String { name }

    static let groups = ["Warm-ups", "Intervals", "Triads", "Scale sequences"]

    /// Position 1 of a scale in the key, low to high, kept on the neck.
    private static func run(_ key: Int, _ t: Guitar.Tuning, _ scale: String, _ style: Guitar.PositionStyle = .box) -> [Guitar.FretNote] {
        Guitar.position(root: key, scale: Guitar.scale(scale), tuning: t, index: 0, style: style)
            .sorted { (t.notes[$0.string] + $0.fret, $0.string) < (t.notes[$1.string] + $1.fret, $1.string) }
    }

    private static func fixed(_ pattern: [Int], strings: [Int], from: Int = 5) -> [Guitar.FretNote] {
        strings.flatMap { s in pattern.map { Guitar.FretNote(string: s, fret: from + $0, degree: "") } }
    }

    private static func pairs(_ l: [Guitar.FretNote], _ gap: Int) -> [Guitar.FretNote] {
        guard l.count > gap else { return l }
        return (0..<(l.count - gap)).flatMap { [l[$0], l[$0 + gap]] }
    }

    private static func groupsOf(_ l: [Guitar.FretNote], _ n: Int) -> [Guitar.FretNote] {
        guard l.count >= n else { return l }
        return (0...(l.count - n)).flatMap { Array(l[$0..<($0 + n)]) }
    }

    private static func upDown(_ l: [Guitar.FretNote]) -> [Guitar.FretNote] { l + l.reversed().dropFirst() }

    static let all: [GuitarExercise] = [
        GuitarExercise(group: "Warm-ups", name: "Chromatic 1-2-3-4", about: "One finger per fret, up every string from the 5th fret and back down.", inKey: false) { _, t in
            fixed([0, 1, 2, 3], strings: Array(t.notes.indices)) + fixed([3, 2, 1, 0], strings: t.notes.indices.reversed())
        },
        GuitarExercise(group: "Warm-ups", name: "Finger independence 1-3-2-4", about: "Skip a finger, come back, keep each finger down until it's needed.", inKey: false) { _, t in
            fixed([0, 2, 1, 3], strings: Array(t.notes.indices))
        },
        GuitarExercise(group: "Warm-ups", name: "Spider walk", about: "Fingers 1 and 3 on one string, 2 and 4 on the next, crossing up the neck.", inKey: false) { _, t in
            (0..<(t.notes.count - 1)).flatMap { s in
                [Guitar.FretNote(string: s, fret: 5, degree: ""), Guitar.FretNote(string: s + 1, fret: 6, degree: ""),
                 Guitar.FretNote(string: s, fret: 7, degree: ""), Guitar.FretNote(string: s + 1, fret: 8, degree: "")]
            }
        },
        GuitarExercise(group: "Warm-ups", name: "Descending 4-3-2-1", about: "The chromatic run backwards: start with the little finger.", inKey: false) { _, t in
            fixed([3, 2, 1, 0], strings: Array(t.notes.indices))
        },
        GuitarExercise(group: "Intervals", name: "Thirds", about: "Each note of the scale with the note two steps above it.", inKey: true) { k, t in pairs(run(k, t, "Major (Ionian)"), 2) },
        GuitarExercise(group: "Intervals", name: "Fourths", about: "Each note with the note three steps above it.", inKey: true) { k, t in pairs(run(k, t, "Major (Ionian)"), 3) },
        GuitarExercise(group: "Intervals", name: "Sixths", about: "Each note with the note five steps above it.", inKey: true) { k, t in pairs(run(k, t, "Major (Ionian)"), 5) },
        GuitarExercise(group: "Triads", name: "Arpeggios in the key", about: "Root, 3rd and 5th of each chord in the key, one after another.", inKey: true) { k, t in
            let l = run(k, t, "Major (Ionian)")
            return (0..<max(0, l.count - 4)).flatMap { [l[$0], l[$0 + 2], l[$0 + 4]] }
        },
        GuitarExercise(group: "Triads", name: "Major triads on the top three strings", about: "The key's major chord in every inversion, up the neck.", inKey: true) { k, t in
            Guitar.triadShapes(root: k, degrees: ["1", "3", "5"], tuning: t, set: max(0, t.notes.count - 3), maxFret: 15).flatMap { $0 }
        },
        GuitarExercise(group: "Triads", name: "Minor triads on the middle strings", about: "The key's relative minor chord in every inversion on the D, G and B strings.", inKey: true) { k, t in
            Guitar.triadShapes(root: (k + 9) % 12, degrees: ["1", "b3", "5"], tuning: t, set: max(0, t.notes.count - 4), maxFret: 15).flatMap { $0 }
        },
        GuitarExercise(group: "Triads", name: "Major triads on the low strings", about: "The key's major chord in every inversion on the A, D and G strings.", inKey: true) { k, t in
            Guitar.triadShapes(root: k, degrees: ["1", "3", "5"], tuning: t, set: min(1, t.notes.count - 3), maxFret: 15).flatMap { $0 }
        },
        GuitarExercise(group: "Scale sequences", name: "Up and down", about: "The major scale in one position, up and back down.", inKey: true) { k, t in upDown(run(k, t, "Major (Ionian)")) },
        GuitarExercise(group: "Scale sequences", name: "Groups of three", about: "1-2-3, 2-3-4, 3-4-5… through the position.", inKey: true) { k, t in groupsOf(run(k, t, "Major (Ionian)"), 3) },
        GuitarExercise(group: "Scale sequences", name: "Groups of four", about: "1-2-3-4, 2-3-4-5… through the position.", inKey: true) { k, t in groupsOf(run(k, t, "Major (Ionian)"), 4) },
        GuitarExercise(group: "Scale sequences", name: "Pentatonic in fours", about: "The major pentatonic box in groups of four.", inKey: true) { k, t in groupsOf(run(k, t, "Major pentatonic"), 4) },
        GuitarExercise(group: "Scale sequences", name: "Three notes per string", about: "The major scale, three notes on every string, up and down.", inKey: true) { k, t in
            upDown(run(k, t, "Major (Ionian)", .threePerString))
        },
    ]
}

// MARK: The window's model

enum GuitarSection: String, CaseIterable, Identifiable {
    case scales = "Scales", chords = "Chords", caged = "CAGED", progressions = "Progressions", identify = "Identify"
    case today = "Today", drills = "Drills", exercises = "Exercises", progress = "Progress"
    case metronome = "Metronome", maps = "Maps", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .scales: return "music.note.list"
        case .chords: return "square.grid.3x3"
        case .caged: return "rectangle.split.3x1"
        case .progressions: return "arrow.right.arrow.left"
        case .identify: return "questionmark.circle"
        case .today: return "sun.max"
        case .drills: return "target"
        case .exercises: return "figure.strengthtraining.traditional"
        case .progress: return "chart.bar"
        case .metronome: return "metronome"
        case .maps: return "pencil.and.outline"
        case .settings: return "gearshape"
        }
    }
    static let groups: [(String, [GuitarSection])] = [
        ("Learn", [.scales, .chords, .caged, .progressions, .identify]),
        ("Practice", [.today, .drills, .exercises, .progress]),
        ("Tools", [.metronome, .maps, .settings]),
    ]

    /// CAGED shapes are a guitar idea, so bass leaves that row out.
    static func groups(for instrument: Instrument) -> [(String, [GuitarSection])] {
        instrument == .guitar ? groups : groups.map { ($0.0, $0.1.filter { $0 != .caged }) }
    }
}

@Observable final class GuitarModel {
    var settings: GuitarSettings {
        didSet {
            save()
            if Self.voice(settings) != Self.voice(oldValue) { sound.voice = Self.voice(settings) }
            if settings.instrument == .bass && section == .caged { section = .scales }
        }
    }
    var progress: GuitarProgress { didSet { save() } }
    var section: GuitarSection = .scales
    var keyRoot = 9
    var scaleName = "Minor pentatonic"
    /// A progression handed over from elsewhere (a song, the library) for the Progressions screen to open.
    var openProgression: Guitar.Progression?
    var chordRequest: (root: Int, symbol: String)?
    @ObservationIgnored let sound = GuitarSound()
    @ObservationIgnored private let file: URL

    init(file: URL = Paths.root.appendingPathComponent("guitar.json")) {
        self.file = file
        let saved = JSONIO.readOrSetAside(GuitarSaved.self, from: file) ?? GuitarSaved()
        settings = saved.settings
        progress = saved.progress
        sound.voice = Self.voice(saved.settings)
    }

    private static func voice(_ s: GuitarSettings) -> GuitarSound.Voice { s.instrument == .bass ? .bass : s.voice }

    private func save() { try? JSONIO.write(GuitarSaved(settings: settings, progress: progress), to: file) }

    var tuning: Guitar.Tuning { isBass ? Guitar.bassTuning(strings: settings.bassStrings) : settings.tuning }
    var isBass: Bool { settings.instrument == .bass }

    /// Sounds a chord shape: strummed on guitar, picked one note at a time (an arpeggio) on bass.
    func strum(_ pitches: [Int]) { sound.strum(pitches, gap: isBass ? 0.3 : 0.03) }
    var streak: Int { GuitarProgress.streak(days: progress.days, today: GuitarProgress.day()) }

    /// Best scores are kept apart for bass; guitar keeps the plain name, so records from before stay guitar's.
    func bestKey(_ name: String) -> String { isBass ? name + "|bass" : name }

    func practised() { progress.days.insert(GuitarProgress.day()) }

    func remember(_ item: String) {
        var r = progress.recents.filter { $0 != item }
        r.insert(item, at: 0)
        progress.recents = Array(r.prefix(20))
    }

    func toggleFavourite(_ item: String) {
        if let i = progress.favourites.firstIndex(of: item) { progress.favourites.remove(at: i) } else { progress.favourites.append(item) }
    }

    /// MIDI pitch at a fret.
    func pitch(_ string: Int, _ fret: Int) -> Int { tuning.notes[string] + fret }

    // MARK: Song link

    /// Every note the song's chords use, as pitch classes.
    static func songNotes(_ spans: [ChordSpan]) -> Set<Int> {
        Set(spans.flatMap { c -> [Int] in
            guard let r = c.root, let q = c.quality, let t = Guitar.chordType(ChordTheory.suffix[q] ?? "") else { return [] }
            return t.degrees.map { (r + Guitar.semitones($0)) % 12 }
        })
    }

    /// A song's chord changes as a progression in its key, repeats merged, at most `limit` chords.
    static func progression(from spans: [ChordSpan], key: Int, title: String, limit: Int = 16) -> Guitar.Progression? {
        var numerals: [String] = []
        for c in spans {
            guard let r = c.root, let q = c.quality, let t = Guitar.chordType(ChordTheory.suffix[q] ?? "") else { continue }
            let n = Guitar.numeral(root: r, type: t, key: key)
            if numerals.last != n { numerals.append(n) }
            if numerals.count == limit { break }
        }
        return numerals.isEmpty ? nil : Guitar.Progression(name: "Chords from \(title)", genre: "From a song", numerals: numerals)
    }

    /// Opens the Guitar window's tools on a song: its key and scale, and its chords as a progression.
    func load(song title: String, analysis: Analysis) {
        keyRoot = analysis.key.root
        scaleName = analysis.key.mode == "minor" ? "Natural minor (Aeolian)" : "Major (Ionian)"
        openProgression = Self.progression(from: analysis.chords, key: analysis.key.root, title: title)
    }
}
