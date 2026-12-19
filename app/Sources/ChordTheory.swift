import Foundation

enum ChordLevel: String, CaseIterable, Identifiable, Codable {
    case basic, full
    var id: String { rawValue }
    var title: String { self == .basic ? "Simple" : "Full" }
}

enum ChordTheory {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    static let intervals: [String: [Int]] = [
        "maj": [0, 4, 7], "min": [0, 3, 7], "7": [0, 4, 7, 10], "maj7": [0, 4, 7, 11], "m7": [0, 3, 7, 10],
        "dim": [0, 3, 6], "sus4": [0, 5, 7], "sus2": [0, 2, 7], "aug": [0, 4, 8],
    ]
    static let suffix: [String: String] = [
        "maj": "", "min": "m", "7": "7", "maj7": "maj7", "m7": "m7", "dim": "dim", "sus4": "sus4", "sus2": "sus2", "aug": "aug",
    ]

    /// Whether chord names read better with flats, for the key as it sounds after transposing.
    static func useFlats(keyRoot: Int?, mode: String?, transpose: Int = 0) -> Bool {
        guard let k = keyRoot else { return false }
        let r = ((k + transpose) % 12 + 12) % 12
        // F, Bb, Eb, Ab, Db, Gb major; D, G, C, F, Bb, Eb minor
        let flatMajors: Set<Int> = [5, 10, 3, 8, 1, 6]
        let flatMinors: Set<Int> = [2, 7, 0, 5, 10, 3]
        return mode == "minor" ? flatMinors.contains(r) : flatMajors.contains(r)
    }

    static func simplify(_ quality: String, _ level: ChordLevel) -> String {
        guard level == .basic else { return quality }
        switch quality {
        case "min", "m7", "dim": return "min"
        default: return "maj"
        }
    }

    /// Display label for a detected chord after transposition, simplification and capo.
    static func label(root: Int?, quality: String?, transpose: Int, level: ChordLevel, capo: Int = 0, flats: Bool) -> String {
        guard let r = root, let q = quality else { return "N.C." }
        let names = flats ? ChordTheory.flats : ChordTheory.sharps
        let shown = ((r + transpose - capo) % 12 + 12) % 12
        return names[shown] + (suffix[simplify(q, level)] ?? "")
    }

    /// Parse a user-typed chord like "F#m7" or "Bbmaj7".
    static func parse(_ s: String) -> (root: Int, quality: String)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let first = t.first, let base = sharps.firstIndex(of: String(first).uppercased()) else { return nil }
        var rest = String(t.dropFirst())
        var root = base
        if rest.hasPrefix("#") { root += 1; rest.removeFirst() } else if rest.hasPrefix("b") { root += 11; rest.removeFirst() }
        root %= 12
        let q: String
        switch rest {
        case "": q = "maj"
        case "m", "min", "-": q = "min"
        case "7": q = "7"
        case "maj7", "M7", "Δ7": q = "maj7"
        case "m7", "min7", "-7": q = "m7"
        case "dim", "°": q = "dim"
        case "sus4", "sus": q = "sus4"
        case "sus2": q = "sus2"
        case "aug", "+": q = "aug"
        default: return nil
        }
        return (root, q)
    }

    static func notes(root: Int, quality: String) -> [Int] {
        (intervals[quality] ?? [0, 4, 7]).map { (root + $0) % 12 }
    }

    // MARK: guitar shapes (strings low E -> high E; -1 muted, 0 open)

    struct GuitarShape {
        var frets: [Int]
        var baseFret: Int // 1 = open position
    }

    private static let open: [String: [Int]] = [
        "C": [-1, 3, 2, 0, 1, 0], "A": [-1, 0, 2, 2, 2, 0], "G": [3, 2, 0, 0, 0, 3], "E": [0, 2, 2, 1, 0, 0],
        "D": [-1, -1, 0, 2, 3, 2], "Am": [-1, 0, 2, 2, 1, 0], "Em": [0, 2, 2, 0, 0, 0], "Dm": [-1, -1, 0, 2, 3, 1],
        "C7": [-1, 3, 2, 3, 1, 0], "A7": [-1, 0, 2, 0, 2, 0], "G7": [3, 2, 0, 0, 0, 1], "E7": [0, 2, 0, 1, 0, 0],
        "D7": [-1, -1, 0, 2, 1, 2], "Am7": [-1, 0, 2, 0, 1, 0], "Em7": [0, 2, 0, 0, 0, 0], "Dm7": [-1, -1, 0, 2, 1, 1],
        "Cmaj7": [-1, 3, 2, 0, 0, 0], "Amaj7": [-1, 0, 2, 1, 2, 0], "Dmaj7": [-1, -1, 0, 2, 2, 2], "Fmaj7": [-1, -1, 3, 2, 1, 0],
        "Gmaj7": [3, 2, 0, 0, 0, 2], "Emaj7": [0, 2, 1, 1, 0, 0], "Asus4": [-1, 0, 2, 2, 3, 0], "Dsus4": [-1, -1, 0, 2, 3, 3],
        "Esus4": [0, 2, 2, 2, 0, 0], "Asus2": [-1, 0, 2, 2, 0, 0], "Dsus2": [-1, -1, 0, 2, 3, 0],
    ]
    // movable shapes relative to the root fret
    private static let eShape: [String: [Int]] = [
        "maj": [0, 2, 2, 1, 0, 0], "min": [0, 2, 2, 0, 0, 0], "7": [0, 2, 0, 1, 0, 0], "m7": [0, 2, 0, 0, 0, 0],
        "maj7": [0, -9, 1, 1, 0, -9], "sus4": [0, 2, 2, 2, 0, 0], "dim": [0, 1, 2, 0, -9, -9], "aug": [0, 3, 2, 1, 1, 0], "sus2": [0, 2, 4, 4, 0, 0],
    ]
    private static let aShape: [String: [Int]] = [
        "maj": [-9, 0, 2, 2, 2, 0], "min": [-9, 0, 2, 2, 1, 0], "7": [-9, 0, 2, 0, 2, 0], "m7": [-9, 0, 2, 0, 1, 0],
        "maj7": [-9, 0, 2, 1, 2, 0], "sus4": [-9, 0, 2, 2, 3, 0], "sus2": [-9, 0, 2, 2, 0, 0], "dim": [-9, 0, 1, 2, 1, -9], "aug": [-9, 0, 3, 2, 2, 1],
    ]

    // MARK: ukulele shapes (standard G C E A tuning, strings left to right as drawn)

    /// Well-known open fingerings; anything else is found by `searchUkulele`.
    private static let ukuleleOpen: [String: [Int]] = [
        "C": [0, 0, 0, 3], "Cm": [0, 3, 3, 3], "C7": [0, 0, 0, 1], "Cmaj7": [0, 0, 0, 2], "Cm7": [3, 3, 3, 3], "Csus4": [0, 0, 1, 3],
        "D": [2, 2, 2, 0], "Dm": [2, 2, 1, 0], "D7": [2, 2, 2, 3], "Dm7": [2, 2, 1, 3], "Dsus4": [0, 2, 3, 0], "Dsus2": [2, 2, 0, 0],
        "E7": [1, 2, 0, 2], "Em": [0, 4, 3, 2], "Em7": [0, 2, 0, 2],
        "F": [2, 0, 1, 0], "Fm": [1, 0, 1, 3], "F7": [2, 3, 1, 0],
        "G": [0, 2, 3, 2], "Gm": [0, 2, 3, 1], "G7": [0, 2, 1, 2], "Gmaj7": [0, 2, 2, 2], "Gm7": [0, 2, 1, 1], "Gsus4": [0, 2, 3, 3],
        "A": [2, 1, 0, 0], "Am": [2, 0, 0, 0], "A7": [0, 1, 0, 0], "Am7": [0, 0, 0, 0], "Amaj7": [1, 1, 0, 0], "Asus4": [2, 2, 0, 0],
        "A#": [3, 2, 1, 1], "D#": [0, 3, 3, 1],
        "B": [4, 3, 2, 2], "Bm": [4, 2, 2, 2], "B7": [2, 3, 2, 2], "Bm7": [2, 2, 2, 2],
    ]
    static let ukuleleTuning = [7, 0, 4, 9] // G C E A

    static func ukuleleShape(root: Int, quality: String) -> GuitarShape {
        let name = sharps[root] + (suffix[quality] ?? "")
        let frets = ukuleleOpen[name] ?? searchUkulele(root: root, quality: quality)
        let fretted = frets.filter { $0 > 0 }
        let base = (fretted.max() ?? 0) <= 4 ? 1 : (fretted.min() ?? 1)
        return GuitarShape(frets: frets, baseFret: base)
    }

    /// Lowest, easiest four-string fingering that plays every note the chord needs
    /// (a four-note chord may leave out its fifth).
    static func searchUkulele(root: Int, quality: String) -> [Int] {
        let iv = intervals[quality] ?? [0, 4, 7]
        let tones = Set(iv.map { (root + $0) % 12 })
        let required = Set(iv.filter { !(iv.count == 4 && $0 == 7) }.map { (root + $0) % 12 })
        var best: [Int] = [0, 0, 0, 0], bestScore = Int.max
        for start in 1...10 {
            let options = ukuleleTuning.map { open in
                ([0] + Array(start...(start + 3))).filter { tones.contains((open + $0) % 12) }
            }
            if options.contains(where: \.isEmpty) { continue }
            for a in options[0] { for b in options[1] { for c in options[2] { for d in options[3] {
                let f = [a, b, c, d]
                let pcs = Set(zip(ukuleleTuning, f).map { ($0 + $1) % 12 })
                guard required.isSubset(of: pcs) else { continue }
                let fretted = f.filter { $0 > 0 }
                let lo = fretted.min() ?? 0, hi = fretted.max() ?? 0
                // a barre covers every string held at the lowest fret
                let atLo = fretted.filter { $0 == lo }.count
                let fingers = fretted.count - (atLo >= 2 ? atLo - 1 : 0)
                guard fingers <= 4, hi - lo <= 3 else { continue }
                let score = hi * 4 + (hi - lo) * 2 + fingers * 3 + (pcs.contains(root) && (ukuleleTuning[0] + a) % 12 != root ? 0 : 1)
                if score < bestScore { bestScore = score; best = f }
            }}}}
        }
        return best
    }

    /// The easiest root-lowest arpeggio shape on a 4- or 5-string bass, from the guitar suite's voicing finder.
    static func bassShape(root: Int, quality: String, strings: Int) -> GuitarShape {
        let type = Guitar.chordType(suffix[quality] ?? "") ?? Guitar.chordTypes[0]
        let frets = Guitar.voicings(root: root, type: type, tuning: Guitar.bassTuning(strings: strings), limit: 1).first?.frets
            ?? [Int](repeating: -1, count: strings)
        let fretted = frets.filter { $0 > 0 }
        return GuitarShape(frets: frets, baseFret: (fretted.max() ?? 0) <= 4 ? 1 : (fretted.min() ?? 1))
    }

    static func guitarShape(root: Int, quality: String) -> GuitarShape {
        let name = sharps[root] + (suffix[quality] ?? "")
        if let f = open[name] { return GuitarShape(frets: f, baseFret: 1) }
        let eFret = ((root - 4) % 12 + 12) % 12
        let aFret = ((root - 9) % 12 + 12) % 12
        let useE = (eFret == 0 ? 12 : eFret) <= (aFret == 0 ? 12 : aFret) && eShape[quality] != nil
        let shape = (useE ? eShape[quality] : aShape[quality]) ?? eShape["maj"]!
        var fret = useE ? eFret : aFret
        if fret == 0 { fret = 12 }
        let frets = shape.map { $0 == -9 ? -1 : $0 + fret }
        return GuitarShape(frets: frets, baseFret: fret)
    }
}
