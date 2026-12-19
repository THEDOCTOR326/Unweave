import Foundation

/// Music theory for the Guitar window: tunings, scales, chord types and shapes, naming chords,
/// scale positions, CAGED, triads and Roman-numeral progressions.
/// Pitch classes run 0-11 from C. Strings are numbered from the lowest (0) up. A fret of -1 is a muted string.
enum Guitar {
    // MARK: Tunings

    struct Tuning: Codable, Hashable, Identifiable {
        var name: String
        var notes: [Int] // MIDI pitch of each open string, lowest first
        var id: String { name + ":" + notes.map(String.init).joined(separator: ",") }
    }

    static let standard = Tuning(name: "Standard", notes: [40, 45, 50, 55, 59, 64])
    static let tunings: [Tuning] = [
        standard,
        Tuning(name: "Drop D", notes: [38, 45, 50, 55, 59, 64]),
        Tuning(name: "Drop C", notes: [36, 43, 48, 53, 57, 62]),
        Tuning(name: "DADGAD", notes: [38, 45, 50, 55, 57, 62]),
        Tuning(name: "Open D", notes: [38, 45, 50, 54, 57, 62]),
        Tuning(name: "Open G", notes: [38, 43, 50, 55, 59, 62]),
        Tuning(name: "Open E", notes: [40, 47, 52, 56, 59, 64]),
        Tuning(name: "Open C", notes: [36, 43, 48, 55, 60, 64]),
        Tuning(name: "FACGCE", notes: [41, 45, 48, 55, 60, 64]),
        Tuning(name: "Eb Standard", notes: [39, 44, 49, 54, 58, 63]),
        Tuning(name: "D Standard", notes: [38, 43, 48, 53, 57, 62]),
        Tuning(name: "B Standard", notes: [35, 40, 45, 50, 54, 59]),
        Tuning(name: "Bb Standard", notes: [34, 39, 44, 49, 53, 58]),
        Tuning(name: "A Standard", notes: [33, 38, 43, 48, 52, 57]),
        Tuning(name: "Ab Standard", notes: [32, 37, 42, 47, 51, 56]),
    ]

    /// Bass in standard tuning: E A D G, or B E A D G on a 5-string.
    static func bassTuning(strings: Int) -> Tuning {
        strings == 5 ? Tuning(name: "5-string bass", notes: [23, 28, 33, 38, 43]) : Tuning(name: "4-string bass", notes: [28, 33, 38, 43])
    }

    /// Same intervals between strings as standard tuning, so CAGED shapes and boxes apply.
    static func isStandardShape(_ t: Tuning) -> Bool {
        t.notes.count == 6 && t.notes.map { $0 - t.notes[0] } == [0, 5, 10, 15, 19, 24]
    }

    // MARK: Note names and degrees

    static let letters = ["C", "D", "E", "F", "G", "A", "B"]
    static let letterPC = [0, 2, 4, 5, 7, 9, 11]
    /// How a key or a lone note is named by default.
    static let rootNames = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    static let pickerNames = ["C", "C#/Db", "D", "D#/Eb", "E", "F", "F#/Gb", "G", "G#/Ab", "A", "A#/Bb", "B"]

    static func name(letter: Int, pc: Int) -> String {
        let diff = ((pc - letterPC[letter]) % 12 + 18) % 12 - 6
        return letters[letter] + String(repeating: diff > 0 ? "#" : "b", count: abs(diff))
    }

    private static func parts(_ degree: String) -> (number: Int, alter: Int) {
        var alter = 0, rest = Substring(degree)
        while let c = rest.first, c == "b" || c == "#" { alter += c == "#" ? 1 : -1; rest = rest.dropFirst() }
        return (Int(rest) ?? 1, alter)
    }

    /// "b3" -> 3, "9" -> 14, "bb7" -> 9
    static func semitones(_ degree: String) -> Int {
        let (n, a) = parts(degree)
        return [0, 2, 4, 5, 7, 9, 11][(n - 1) % 7] + 12 * ((n - 1) / 7) + a
    }

    static func letterOffset(_ degree: String) -> Int { (parts(degree).number - 1) % 7 }

    /// Names for each degree above a root, one letter per degree, choosing the root's spelling that needs
    /// the fewest sharps and flats (and never double ones when a single spelling exists).
    static func spell(root: Int, degrees: [String]) -> [String] {
        let candidates = (0..<7).filter { abs(((root - letterPC[$0]) % 12 + 18) % 12 - 6) <= 1 }
        var best: [String] = [], bestCost = Int.max
        for l in candidates {
            let names = degrees.map { name(letter: (l + letterOffset($0)) % 7, pc: (root + semitones($0)) % 12) }
            var cost = names.reduce(0) { acc, n in let a = n.count - 1; return acc + a + (a >= 2 ? 10 : 0) } * 2
            if names.first != rootNames[root] { cost += 1 }
            if cost < bestCost { bestCost = cost; best = names }
        }
        return best
    }

    enum Role { case root, third, fifth, seventh, other }

    static func role(_ degree: String) -> Role {
        switch (parts(degree).number - 1) % 7 + 1 {
        case 1: return .root
        case 3: return .third
        case 5: return .fifth
        case 7: return .seventh
        default: return .other
        }
    }

    /// "b3" -> "m3", "5" -> "P5", "1" -> "R"
    static func intervalName(_ degree: String) -> String {
        let (n, a) = parts(degree)
        if n == 1 && a == 0 { return "R" }
        let perfect = [1, 4, 5].contains((n - 1) % 7 + 1)
        let q: String
        if perfect { q = a == 0 ? "P" : (a < 0 ? "d" : "A") } else { q = a == 0 ? "M" : (a == -1 ? "m" : (a < -1 ? "d" : "A")) }
        return q + String(n)
    }

    // MARK: Scales

    struct Scale: Hashable, Identifiable {
        let name: String
        let degrees: [String]
        var id: String { name }
        var isMinor: Bool { degrees.contains("b3") }
    }

    static let scales: [Scale] = [
        Scale(name: "Major (Ionian)", degrees: ["1", "2", "3", "4", "5", "6", "7"]),
        Scale(name: "Natural minor (Aeolian)", degrees: ["1", "2", "b3", "4", "5", "b6", "b7"]),
        Scale(name: "Major pentatonic", degrees: ["1", "2", "3", "5", "6"]),
        Scale(name: "Minor pentatonic", degrees: ["1", "b3", "4", "5", "b7"]),
        Scale(name: "Blues", degrees: ["1", "b3", "4", "b5", "5", "b7"]),
        Scale(name: "Dorian", degrees: ["1", "2", "b3", "4", "5", "6", "b7"]),
        Scale(name: "Phrygian", degrees: ["1", "b2", "b3", "4", "5", "b6", "b7"]),
        Scale(name: "Lydian", degrees: ["1", "2", "3", "#4", "5", "6", "7"]),
        Scale(name: "Mixolydian", degrees: ["1", "2", "3", "4", "5", "6", "b7"]),
        Scale(name: "Locrian", degrees: ["1", "b2", "b3", "4", "b5", "b6", "b7"]),
        Scale(name: "Harmonic minor", degrees: ["1", "2", "b3", "4", "5", "b6", "7"]),
        Scale(name: "Melodic minor", degrees: ["1", "2", "b3", "4", "5", "6", "7"]),
        Scale(name: "Whole tone", degrees: ["1", "2", "3", "#4", "#5", "b7"]),
        Scale(name: "Diminished (whole-half)", degrees: ["1", "2", "b3", "4", "b5", "b6", "6", "7"]),
    ]

    static func scale(_ name: String) -> Scale { scales.first { $0.name == name } ?? scales[0] }

    // MARK: Chord types

    struct ChordType: Hashable, Identifiable {
        let symbol: String
        let name: String
        let family: String
        let degrees: [String]
        var id: String { symbol }
        /// Tones a shape may leave out: the plain 5th once there are four or more notes, the plain 9th once there are six.
        var optional: Set<String> {
            var o: Set<String> = []
            if degrees.count >= 4 && degrees.contains("5") { o.insert("5") }
            if degrees.count >= 6 && degrees.contains("9") { o.insert("9") }
            return o
        }
        var isMinor: Bool { degrees.contains("b3") }
    }

    static let chordTypes: [ChordType] = [
        ChordType(symbol: "", name: "major", family: "Triads", degrees: ["1", "3", "5"]),
        ChordType(symbol: "m", name: "minor", family: "Triads", degrees: ["1", "b3", "5"]),
        ChordType(symbol: "dim", name: "diminished", family: "Triads", degrees: ["1", "b3", "b5"]),
        ChordType(symbol: "aug", name: "augmented", family: "Triads", degrees: ["1", "3", "#5"]),
        ChordType(symbol: "sus2", name: "suspended 2nd", family: "Triads", degrees: ["1", "2", "5"]),
        ChordType(symbol: "sus4", name: "suspended 4th", family: "Triads", degrees: ["1", "4", "5"]),
        ChordType(symbol: "5", name: "power chord", family: "Triads", degrees: ["1", "5"]),
        ChordType(symbol: "6", name: "major 6th", family: "6ths and adds", degrees: ["1", "3", "5", "6"]),
        ChordType(symbol: "m6", name: "minor 6th", family: "6ths and adds", degrees: ["1", "b3", "5", "6"]),
        ChordType(symbol: "6/9", name: "six nine", family: "6ths and adds", degrees: ["1", "3", "5", "6", "9"]),
        ChordType(symbol: "m6/9", name: "minor six nine", family: "6ths and adds", degrees: ["1", "b3", "5", "6", "9"]),
        ChordType(symbol: "add9", name: "add nine", family: "6ths and adds", degrees: ["1", "3", "5", "9"]),
        ChordType(symbol: "madd9", name: "minor add nine", family: "6ths and adds", degrees: ["1", "b3", "5", "9"]),
        ChordType(symbol: "add11", name: "add eleven", family: "6ths and adds", degrees: ["1", "3", "5", "11"]),
        ChordType(symbol: "7", name: "dominant 7th", family: "7ths", degrees: ["1", "3", "5", "b7"]),
        ChordType(symbol: "maj7", name: "major 7th", family: "7ths", degrees: ["1", "3", "5", "7"]),
        ChordType(symbol: "m7", name: "minor 7th", family: "7ths", degrees: ["1", "b3", "5", "b7"]),
        ChordType(symbol: "m(maj7)", name: "minor major 7th", family: "7ths", degrees: ["1", "b3", "5", "7"]),
        ChordType(symbol: "dim7", name: "diminished 7th", family: "7ths", degrees: ["1", "b3", "b5", "bb7"]),
        ChordType(symbol: "m7b5", name: "half-diminished", family: "7ths", degrees: ["1", "b3", "b5", "b7"]),
        ChordType(symbol: "7sus4", name: "7th suspended 4th", family: "7ths", degrees: ["1", "4", "5", "b7"]),
        ChordType(symbol: "7#5", name: "augmented 7th", family: "7ths", degrees: ["1", "3", "#5", "b7"]),
        ChordType(symbol: "7b5", name: "7th flat 5", family: "7ths", degrees: ["1", "3", "b5", "b7"]),
        ChordType(symbol: "maj7#5", name: "augmented major 7th", family: "7ths", degrees: ["1", "3", "#5", "7"]),
        ChordType(symbol: "9", name: "dominant 9th", family: "9ths", degrees: ["1", "3", "5", "b7", "9"]),
        ChordType(symbol: "maj9", name: "major 9th", family: "9ths", degrees: ["1", "3", "5", "7", "9"]),
        ChordType(symbol: "m9", name: "minor 9th", family: "9ths", degrees: ["1", "b3", "5", "b7", "9"]),
        ChordType(symbol: "7b9", name: "7th flat 9", family: "9ths", degrees: ["1", "3", "5", "b7", "b9"]),
        ChordType(symbol: "7#9", name: "7th sharp 9", family: "9ths", degrees: ["1", "3", "5", "b7", "#9"]),
        ChordType(symbol: "9sus4", name: "9th suspended 4th", family: "9ths", degrees: ["1", "4", "5", "b7", "9"]),
        ChordType(symbol: "11", name: "dominant 11th", family: "11ths", degrees: ["1", "5", "b7", "9", "11"]),
        ChordType(symbol: "m11", name: "minor 11th", family: "11ths", degrees: ["1", "b3", "5", "b7", "9", "11"]),
        ChordType(symbol: "7#11", name: "7th sharp 11", family: "11ths", degrees: ["1", "3", "5", "b7", "#11"]),
        ChordType(symbol: "maj7#11", name: "major 7th sharp 11", family: "11ths", degrees: ["1", "3", "5", "7", "#11"]),
        ChordType(symbol: "13", name: "dominant 13th", family: "13ths", degrees: ["1", "3", "5", "b7", "9", "13"]),
        ChordType(symbol: "maj13", name: "major 13th", family: "13ths", degrees: ["1", "3", "5", "7", "9", "13"]),
        ChordType(symbol: "m13", name: "minor 13th", family: "13ths", degrees: ["1", "b3", "5", "b7", "9", "13"]),
        ChordType(symbol: "13b9", name: "13th flat 9", family: "13ths", degrees: ["1", "3", "5", "b7", "b9", "13"]),
        ChordType(symbol: "13#11", name: "13th sharp 11", family: "13ths", degrees: ["1", "3", "b7", "#11", "13"]),
        ChordType(symbol: "7b13", name: "7th flat 13", family: "13ths", degrees: ["1", "3", "5", "b7", "b13"]),
        ChordType(symbol: "7#5#9", name: "altered (sharp 5, sharp 9)", family: "Altered", degrees: ["1", "3", "#5", "b7", "#9"]),
        ChordType(symbol: "7b5b9", name: "altered (flat 5, flat 9)", family: "Altered", degrees: ["1", "3", "b5", "b7", "b9"]),
    ]

    static func chordType(_ symbol: String) -> ChordType? { chordTypes.first { $0.symbol == symbol } }

    static func chordName(root: Int, type: ChordType) -> String { spell(root: root, degrees: ["1"] + type.degrees)[0] + type.symbol }

    // MARK: Chord shapes

    struct Voicing: Hashable {
        var frets: [Int]
        var fingers: [Int]  // 0 for open or muted strings
        var barre: Int?     // the fret the first finger lays across, if any
        var lowest: Int { frets.filter { $0 > 0 }.min() ?? 0 }
    }

    /// Finger numbers: up to four notes take fingers in order of fret (then string). More notes need the first
    /// finger to barre the lowest fret, with the others one finger per fret where they fit. Nil if it can't be fingered.
    static func fingering(_ frets: [Int]) -> (fingers: [Int], barre: Int?)? {
        let fretted = frets.enumerated().filter { $0.element > 0 }.sorted { ($0.element, $0.offset) < ($1.element, $1.offset) }
        var fingers = frets.map { _ in 0 }
        guard let lo = fretted.first?.element else { return (fingers, nil) }
        if fretted.count <= 4 {
            for (i, n) in fretted.enumerated() { fingers[n.offset] = i + 1 }
            return (fingers, nil)
        }
        let atLo = fretted.filter { $0.element == lo }.map(\.offset).sorted()
        guard atLo.count >= 2, let a = atLo.first, let b = atLo.last, (a...b).allSatisfy({ frets[$0] >= lo }) else { return nil }
        atLo.forEach { fingers[$0] = 1 }
        let rest = fretted.filter { $0.element > lo }
        var spread: [Int] = [], prev = 1
        for n in rest { prev = max(prev + 1, n.element - lo + 1); spread.append(prev) }
        let use = (spread.last ?? 1) <= 4 ? spread : Array(2..<(2 + rest.count))
        guard (use.last ?? 1) <= 4 else { return nil }
        for (n, f) in zip(rest, use) { fingers[n.offset] = f }
        return (fingers, lo)
    }

    /// Root-position shapes for a chord across the neck, easiest first per area, sorted from the nut up.
    static func voicings(root: Int, type: ChordType, tuning: Tuning, maxFret: Int = 15, limit: Int = 6) -> [Voicing] {
        let tones = Set(type.degrees.map { (root + semitones($0)) % 12 })
        let needed = Set(type.degrees.filter { !type.optional.contains($0) }.map { (root + semitones($0)) % 12 })
        let n = tuning.notes.count
        let minStrings = min(type.degrees.count == 2 ? 2 : 3, n)
        var scored: [(Voicing, Int)] = []
        var seen = Set<[Int]>()
        var cur = [Int](repeating: -1, count: n)

        func evaluate() {
            let sounding = cur.indices.filter { cur[$0] >= 0 }
            guard sounding.count >= minStrings, let first = sounding.first, let last = sounding.last else { return }
            let pitches = sounding.map { tuning.notes[$0] + cur[$0] }
            guard pitches.min().map({ $0 % 12 }) == root, needed.isSubset(of: Set(pitches.map { $0 % 12 })) else { return }
            guard !seen.contains(cur), let fing = fingering(cur) else { return }
            seen.insert(cur)
            let fretted = cur.filter { $0 > 0 }
            let span = (fretted.max() ?? 0) - (fretted.min() ?? 0)
            let gaps = (first...last).filter { cur[$0] < 0 }.count
            let used = Set(fing.fingers.filter { $0 > 0 }).count
            // Shapes near the nut cost less, so the open chord leads where one exists.
            let score = (n - sounding.count) * 3 + gaps * 4 + used + span + (fretted.min() ?? 0)
            scored.append((Voicing(frets: cur, fingers: fing.fingers, barre: fing.barre), score))
        }

        for lo in 1...max(1, maxFret - 3) {
            let options: [[Int]] = (0..<n).map { s in
                var o = [-1]
                if lo <= 3 && tones.contains(tuning.notes[s] % 12) { o.append(0) }
                o += (lo...(lo + 3)).filter { tones.contains((tuning.notes[s] + $0) % 12) }
                return o
            }
            func dfs(_ s: Int, started: Bool, gaps: Int) {
                if s == n { evaluate(); return }
                for f in options[s] {
                    if f < 0 {
                        cur[s] = -1
                        dfs(s + 1, started: started, gaps: started ? gaps + 1 : 0)
                    } else {
                        if !started && (tuning.notes[s] + f) % 12 != root { continue } // the lowest string played is the root
                        if gaps > 1 { continue }
                        cur[s] = f
                        dfs(s + 1, started: true, gaps: gaps)
                    }
                }
                cur[s] = -1
            }
            dfs(0, started: false, gaps: 0)
        }
        var chosen: [Voicing] = []
        for (v, _) in scored.sorted(by: { $0.1 < $1.1 || ($0.1 == $1.1 && $0.0.lowest < $1.0.lowest) }) {
            if chosen.contains(where: { abs($0.lowest - v.lowest) < 2 }) { continue }
            chosen.append(v)
            if chosen.count == limit { break }
        }
        return chosen.sorted { $0.lowest < $1.lowest }
    }

    // MARK: Scales for a song

    struct ScaleSuggestion: Hashable {
        let root: Int
        let scale: Scale
        let why: String
        let outside: [Int] // the scale's pitch classes that none of the song's chords use
    }

    /// The scales that suit a key, most usual first. Scales whose notes all appear in the song's chords move
    /// ahead; among equals the usual order stays. Without chords, the usual order.
    static func suggestedScales(root: Int, minor: Bool, songNotes: Set<Int>) -> [ScaleSuggestion] {
        let relativeMinor = (root + 9) % 12
        let picks: [(Int, String, String)] = minor ? [
            (root, "Natural minor (Aeolian)", "The key's own notes"),
            (root, "Minor pentatonic", "Five safe notes, the usual pick for solos"),
            (root, "Blues", "Minor pentatonic plus the blue note"),
            (root, "Dorian", "Minor with a brighter 6th, for funk, jazz and rock"),
            (root, "Harmonic minor", "A raised 7th, for songs with a major V chord"),
            (root, "Melodic minor", "Raised 6th and 7th, for jazz lines"),
            (root, "Phrygian", "A dark flat 2nd, for metal and flamenco"),
        ] : [
            (root, "Major (Ionian)", "The key's own notes"),
            (root, "Major pentatonic", "Five safe notes, the usual pick for melodies and solos"),
            (relativeMinor, "Minor pentatonic", "The relative minor's pentatonic: the same five notes in the familiar boxes"),
            (relativeMinor, "Blues", "The relative minor's blues scale, for a bluesy edge"),
            (root, "Mixolydian", "Major with a flat 7th, for rock and blues"),
            (root, "Lydian", "Major with a raised 4th, for a floating sound"),
        ]
        let all = picks.map { r, name, why -> ScaleSuggestion in
            let s = scale(name)
            let pcs = s.degrees.map { (r + semitones($0)) % 12 }
            return ScaleSuggestion(root: r, scale: s, why: why, outside: songNotes.isEmpty ? [] : pcs.filter { !songNotes.contains($0) })
        }
        return all.enumerated()
            .sorted { ($0.element.outside.count, $0.offset) < ($1.element.outside.count, $1.offset) }
            .map(\.element)
    }

    // MARK: Naming a chord from notes

    struct Match: Hashable {
        let root: Int
        let type: ChordType
        let bass: Int
        let missing: [String]
        let name: String
        let score: Int
    }

    static func identify(frets: [Int], tuning: Tuning) -> [Match] {
        let played = frets.enumerated().filter { $0.element >= 0 && $0.offset < tuning.notes.count }.map { tuning.notes[$0.offset] + $0.element }
        guard let low = played.min() else { return [] }
        return identify(pcs: Set(played.map { $0 % 12 }), bass: low % 12)
    }

    /// Every chord the notes could be, best first: exact before partial, root in the bass before inversions,
    /// simple before extended. Shells may leave out the 5th; rootless voicings of 4+ note chords leave out the root.
    static func identify(pcs: Set<Int>, bass: Int) -> [Match] {
        guard pcs.count >= 2 else { return [] }
        var out: [Match] = []
        for root in 0..<12 {
            for (i, t) in chordTypes.enumerated() {
                let tonePCs = t.degrees.map { (root + semitones($0)) % 12 }
                guard pcs.isSubset(of: Set(tonePCs)) else { continue }
                let missing = zip(t.degrees, tonePCs).filter { !pcs.contains($0.1) }.map(\.0)
                let allowed = t.optional.union(t.degrees.count >= 4 ? ["1"] : [])
                guard missing.allSatisfy({ allowed.contains($0) }) else { continue }
                let rootless = missing.contains("1")
                let score = missing.count * 3 + (rootless ? 4 : 0) + (bass == root ? 0 : 3) + i / 8
                let spelled = spell(root: root, degrees: t.degrees)
                var name = spelled[0] + t.symbol
                if bass != root {
                    let b = tonePCs.firstIndex(of: bass).map { spelled[$0] } ?? rootNames[bass]
                    name += "/" + b
                }
                out.append(Match(root: root, type: t, bass: bass, missing: missing, name: name, score: score))
            }
        }
        var names = Set<String>()
        // A chord the notes spell exactly makes rootless readings of the same notes noise.
        let exact = out.contains { $0.missing.isEmpty }
        return out.sorted { $0.score < $1.score }.filter { !(exact && $0.missing.contains("1")) && names.insert($0.name).inserted }
    }

    // MARK: Scale positions

    struct FretNote: Hashable {
        let string: Int
        let fret: Int
        let degree: String
    }

    enum PositionStyle: String, CaseIterable, Identifiable {
        case box = "Boxes", threePerString = "3 per string"
        var id: String { rawValue }
    }

    static func positionCount(_ scale: Scale, style: PositionStyle) -> Int {
        style == .threePerString && scale.degrees.count >= 6 ? scale.degrees.count : 5
    }

    /// Walks up the scale from degree `start` on the lowest string, `perString` notes on each string.
    /// Position 1 starts on the root; later positions move up the neck, and drop an octave if they'd all sit past the 12th fret.
    private static func walk(root: Int, degrees: [String], tuning: Tuning, start: Int, perString: Int) -> [FretNote] {
        let steps = degrees.map { semitones($0) % 12 }
        let low = tuning.notes[0]
        let rootPitch = low + ((root - low) % 12 + 12) % 12
        var pitch = rootPitch + ((steps[start] - steps[0]) % 12 + 12) % 12
        var idx = start
        var out: [(Int, Int, Int)] = []
        for s in tuning.notes.indices {
            for k in 0..<perString {
                if !(s == 0 && k == 0) {
                    idx = (idx + 1) % steps.count
                    let pc = (root + steps[idx]) % 12
                    pitch += ((pc - pitch % 12) % 12 + 12) % 12 == 0 ? 12 : ((pc - pitch % 12) % 12 + 12) % 12
                }
                out.append((s, pitch, idx))
            }
        }
        var notes = out.map { FretNote(string: $0.0, fret: $0.1 - tuning.notes[$0.0], degree: degrees[$0.2]) }
        while notes.contains(where: { $0.fret < 0 }) { notes = notes.map { FretNote(string: $0.string, fret: $0.fret + 12, degree: $0.degree) } }
        if notes.allSatisfy({ $0.fret >= 12 }) { notes = notes.map { FretNote(string: $0.string, fret: $0.fret - 12, degree: $0.degree) } }
        return notes
    }

    /// A position of a scale (index from 0). Boxes: pentatonics are the standard two-notes-per-string boxes;
    /// other scales show their notes inside the matching pentatonic box's frets, one fret lower to one higher.
    static func position(root: Int, scale: Scale, tuning: Tuning, index: Int, style: PositionStyle) -> [FretNote] {
        let d = scale.degrees
        if style == .threePerString && d.count >= 6 {
            return walk(root: root, degrees: d, tuning: tuning, start: index % d.count, perString: 3)
        }
        if d.count == 5 { return walk(root: root, degrees: d, tuning: tuning, start: index % 5, perString: 2) }
        let parent = scale.isMinor ? ["1", "b3", "4", "5", "b7"] : ["1", "2", "3", "5", "6"]
        let box = walk(root: root, degrees: parent, tuning: tuning, start: index % 5, perString: 2)
        let lo = max(0, (box.map(\.fret).min() ?? 0) - 1), hi = box.map(\.fret).max() ?? 4
        return wholeNeck(root: root, degrees: d, tuning: tuning, frets: hi).filter { $0.fret >= lo }
    }

    /// Every note of a scale or chord on the neck up to `frets`.
    static func wholeNeck(root: Int, degrees: [String], tuning: Tuning, frets: Int) -> [FretNote] {
        let byPC = Dictionary(degrees.map { ((root + semitones($0)) % 12, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [FretNote] = []
        for s in tuning.notes.indices {
            for f in 0...max(0, frets) {
                if let deg = byPC[(tuning.notes[s] + f) % 12] { out.append(FretNote(string: s, fret: f, degree: deg)) }
            }
        }
        return out
    }

    // MARK: Triads in a scale

    struct Triad: Hashable {
        let numeral: String
        let root: Int
        let symbol: String
        var degrees: [String] {
            switch symbol {
            case "m": return ["1", "b3", "5"]
            case "dim": return ["1", "b3", "b5"]
            case "aug": return ["1", "3", "#5"]
            default: return ["1", "3", "5"]
            }
        }
    }

    static let romans = ["I", "II", "III", "IV", "V", "VI", "VII"]

    /// The seven triads built on each note of a seven-note scale.
    static func diatonicTriads(root: Int, scale: Scale) -> [Triad] {
        let d = scale.degrees
        guard d.count == 7 else { return [] }
        let st = d.map { semitones($0) % 12 }
        return (0..<7).map { i in
            let third = (st[(i + 2) % 7] - st[i] + 12) % 12, fifth = (st[(i + 4) % 7] - st[i] + 12) % 12
            let (number, alter) = parts(d[i])
            let acc = alter < 0 ? "b" : (alter > 0 ? "#" : "")
            let roman = romans[number - 1]
            let symbol: String, numeral: String
            switch (third, fifth) {
            case (3, 6): symbol = "dim"; numeral = acc + roman.lowercased() + "°"
            case (3, _): symbol = "m"; numeral = acc + roman.lowercased()
            case (4, 8): symbol = "aug"; numeral = acc + roman + "+"
            default: symbol = ""; numeral = acc + roman
            }
            return Triad(numeral: numeral, root: (root + st[i]) % 12, symbol: symbol)
        }
    }

    /// Close triad shapes on three neighbouring strings (lowest string `set`), every inversion, up the neck.
    static func triadShapes(root: Int, degrees: [String], tuning: Tuning, set: Int, maxFret: Int) -> [[FretNote]] {
        guard set + 2 < tuning.notes.count else { return [] }
        let pcs = degrees.map { (root + semitones($0)) % 12 }
        var out: [[FretNote]] = []
        for inv in 0..<3 {
            let order = (0..<3).map { (inv + $0) % 3 }
            for f0 in 0...maxFret where (tuning.notes[set] + f0) % 12 == pcs[order[0]] {
                var shape = [FretNote(string: set, fret: f0, degree: degrees[order[0]])]
                for k in 1...2 {
                    let s = set + k
                    let cands = (max(0, f0 - 4)...min(maxFret, f0 + 4)).filter { (tuning.notes[s] + $0) % 12 == pcs[order[k]] }
                    if let f = cands.min(by: { abs($0 - f0) < abs($1 - f0) }) { shape.append(FretNote(string: s, fret: f, degree: degrees[order[k]])) }
                }
                let fs = shape.map(\.fret)
                if shape.count == 3, (fs.max() ?? 0) - (fs.min() ?? 0) <= 4 { out.append(shape) }
            }
        }
        return out.sorted { ($0.map(\.fret).min() ?? 0) < ($1.map(\.fret).min() ?? 0) }
    }

    // MARK: CAGED

    struct CagedShape: Hashable {
        let letter: String
        let frets: [Int]
        var low: Int { frets.filter { $0 >= 0 }.min() ?? 0 }
        var high: Int { frets.max() ?? 0 }
    }

    private static let cagedMajor: [(String, Int, [Int?])] = [
        ("C", 1, [nil, 0, -1, -3, -2, -3]), ("A", 1, [nil, 0, 2, 2, 2, 0]), ("G", 0, [0, -1, -3, -3, -3, 0]),
        ("E", 0, [0, 2, 2, 1, 0, 0]), ("D", 2, [nil, nil, 0, 2, 3, 2]),
    ]
    private static let cagedMinor: [(String, Int, [Int?])] = [
        ("C", 1, [nil, 0, -2, -3, -2, nil]), ("A", 1, [nil, 0, 2, 2, 1, 0]), ("G", 0, [0, -2, -3, -3, 0, 0]),
        ("E", 0, [0, 2, 2, 0, 0, 0]), ("D", 2, [nil, nil, 0, 2, 3, 1]),
    ]

    /// The five CAGED chord shapes of a key, from the lowest up the neck. Empty for tunings that aren't standard-shaped.
    static func caged(root: Int, minor: Bool, tuning: Tuning) -> [CagedShape] {
        guard isStandardShape(tuning) else { return [] }
        return (minor ? cagedMinor : cagedMajor).map { letter, rootString, offsets in
            var r = ((root - tuning.notes[rootString]) % 12 + 12) % 12
            if r + (offsets.compactMap { $0 }.min() ?? 0) < 0 { r += 12 }
            return CagedShape(letter: letter, frets: offsets.map { $0.map { $0 + r } ?? -1 })
        }.sorted { $0.low < $1.low }
    }

    // MARK: Roman numerals and progressions

    struct Progression: Codable, Hashable, Identifiable {
        var id = UUID()
        var name: String
        var genre: String
        var numerals: [String]
    }

    private static let upperSuffix: [String: String] = ["+": "aug", "aug": "aug", "alt": "7#5#9"]
    private static let lowerSuffix: [String: String] = [
        "": "m", "°": "dim", "dim": "dim", "°7": "dim7", "dim7": "dim7", "ø": "m7b5", "ø7": "m7b5", "7": "m7", "6": "m6",
        "9": "m9", "11": "m11", "13": "m13", "maj7": "m(maj7)", "add9": "madd9", "6/9": "m6/9",
    ]

    /// "bVII7" -> (degree "b7", type 7)
    static func parse(numeral s: String) -> (degree: String, type: ChordType)? {
        var rest = Substring(s.trimmingCharacters(in: .whitespaces))
        var acc = ""
        while let c = rest.first, c == "b" || c == "#" { acc.append(c); rest = rest.dropFirst() }
        guard let roman = romans.reversed().first(where: { rest.uppercased().hasPrefix($0) }) else { return nil }
        let upper = rest.first?.isUppercase ?? true
        let suffix = String(rest.dropFirst(roman.count))
        let symbol = upper ? (upperSuffix[suffix] ?? suffix) : (lowerSuffix[suffix] ?? (chordType(suffix) != nil && suffix.hasPrefix("m") ? suffix : ""))
        guard let type = chordType(symbol), upper || lowerSuffix[suffix] != nil || symbol == suffix else { return nil }
        return (acc + String(romans.firstIndex(of: roman)! + 1), type)
    }

    /// The letter a key's tonic is spelled with, as in its major scale.
    private static func keyLetter(_ key: Int) -> Int {
        letters.firstIndex(of: String(spell(root: key, degrees: ["1", "2", "3", "4", "5", "6", "7"])[0].prefix(1))) ?? 0
    }

    static func noteName(key: Int, degree: String) -> String {
        name(letter: (keyLetter(key) + letterOffset(degree)) % 7, pc: (key + semitones(degree)) % 12)
    }

    static func chord(numeral: String, key: Int) -> (root: Int, type: ChordType, name: String)? {
        guard let (degree, type) = parse(numeral: numeral) else { return nil }
        let root = (key + semitones(degree)) % 12
        return (root, type, noteName(key: key, degree: degree) + type.symbol)
    }

    static func chordName(numeral: String, key: Int) -> String? { chord(numeral: numeral, key: key)?.name }

    private static let degreeOf = ["1", "b2", "2", "b3", "3", "4", "#4", "5", "b6", "6", "b7", "7"]
    private static let lowerOf: [String: String] = Dictionary(uniqueKeysWithValues: lowerSuffix.filter { !["°", "ø", "dim7"].contains($0.key) }.map { ($0.value, $0.key) })

    /// The numeral for a chord in a key, the usual way: lower case for minor-type chords (vi, viiø7), upper otherwise.
    static func numeral(root: Int, type: ChordType, key: Int) -> String {
        let degree = degreeOf[((root - key) % 12 + 12) % 12]
        let acc = String(degree.prefix { $0 == "b" || $0 == "#" })
        let roman = romans[Int(degree.dropFirst(acc.count))! - 1]
        if let suffix = lowerOf[type.symbol] { return acc + roman.lowercased() + suffix }
        return acc + roman + (type.symbol == "aug" ? "+" : type.symbol)
    }

    static let diatonic: [String: [String]] = [
        "Major triads": ["I", "ii", "iii", "IV", "V", "vi", "vii°"],
        "Major 7ths": ["Imaj7", "ii7", "iii7", "IVmaj7", "V7", "vi7", "viiø7"],
        "Minor triads": ["i", "ii°", "bIII", "iv", "v", "bVI", "bVII", "V"],
        "Minor 7ths": ["i7", "iiø7", "bIIImaj7", "iv7", "v7", "bVImaj7", "bVII7", "V7"],
    ]

    static let library: [Progression] = [
        ("Pop", "Four-chord pop", "I V vi IV"), ("Pop", "Starts on the minor", "vi IV I V"), ("Pop", "Fifties doo-wop", "I vi IV V"),
        ("Pop", "Pop lift", "I IV vi V"), ("Pop", "Climbing pop", "I iii IV V"), ("Pop", "Subdominant start", "IV I V vi"),
        ("Rock", "Three-chord rock", "I IV V"), ("Rock", "Mixolydian rock", "I bVII IV"), ("Rock", "Aeolian rock", "i bVI bVII"),
        ("Rock", "Power climb", "I bIII IV"), ("Rock", "Rock and roll turnaround", "I IV I V"),
        ("Blues", "12-bar blues", "I7 I7 I7 I7 IV7 IV7 I7 I7 V7 IV7 I7 V7"),
        ("Blues", "Quick-change blues", "I7 IV7 I7 I7 IV7 IV7 I7 I7 V7 IV7 I7 V7"),
        ("Blues", "Minor blues", "i7 i7 i7 i7 iv7 iv7 i7 i7 bVI7 V7 i7 V7"), ("Blues", "8-bar blues", "I7 V7 IV7 IV7 I7 V7 I7 V7"),
        ("Jazz", "Major ii-V-I", "ii7 V7 Imaj7 Imaj7"), ("Jazz", "Minor ii-V-i", "iiø7 V7 i7 i7"), ("Jazz", "Rhythm turnaround", "Imaj7 vi7 ii7 V7"),
        ("Jazz", "Three-six-two-five", "iii7 vi7 ii7 V7"), ("Jazz", "Tritone substitute", "ii7 bII7 Imaj7 Imaj7"),
        ("Jazz", "Backdoor resolution", "iv7 bVII7 Imaj7 Imaj7"),
        ("Latin", "Andalusian cadence", "i bVII bVI V"), ("Latin", "Minor vamp", "i iv V i"), ("Latin", "Son groove", "I IV V IV"),
        ("Motown", "Motown climb", "I ii iii IV"), ("Motown", "Soul ii-V", "ii7 V7 I I"),
        ("Gospel", "Gospel walk", "I I7 IV iv I"), ("Gospel", "Six-two-five-one", "vi7 ii7 V7 I"),
        ("Folk", "Folk song", "I IV I V"), ("Folk", "Ballad", "I vi IV V"),
        ("Country", "Country two-step", "I I IV IV V V I I"), ("Country", "Country turnaround", "I V IV I"),
        ("R&B", "R&B descent", "IVmaj7 iii7 ii7 Imaj7"), ("R&B", "Slow jam", "ii9 V13 Imaj9 Imaj9"),
        ("Reggae", "One-drop", "I IV"), ("Reggae", "Rocksteady", "I V IV V"),
        ("Classical", "Perfect cadence", "I IV V I"), ("Classical", "Plagal cadence", "I IV I"),
        ("Classical", "Circle of fifths", "I IV vii° iii vi ii V I"), ("Classical", "Baroque canon", "I V vi iii IV I IV V"),
        ("Funk", "Dorian funk", "i7 IV9"), ("Funk", "One-chord funk", "I9"),
        ("Metal", "Phrygian chug", "i bII i bVII"), ("Punk", "Punk", "I V IV V"),
        ("Modal", "Lydian float", "I II"), ("Modal", "Mixolydian vamp", "I bVII"),
    ].map { Progression(name: $0.1, genre: $0.0, numerals: $0.2.split(separator: " ").map(String.init)) }

    // MARK: Where a chord likes to go

    struct Resolution: Hashable {
        let root: Int
        let type: ChordType
        let why: String
    }

    static func resolutions(root: Int, type: ChordType) -> [Resolution] {
        let up4 = (root + 5) % 12
        var out: [(Int, String, String)] = []
        let s = type.symbol
        if ["7", "9", "13", "7b9", "7#9", "7#5", "7b5", "7#5#9", "7b5b9", "13b9", "13#11", "7#11", "7b13", "11"].contains(s) {
            out = [(up4, "", "Its 3rd rises a half step to the new root and its 7th falls to the new 3rd (V7 to I)."),
                   (up4, "m", "The same pull into a minor chord (V7 to i)."),
                   ((root + 2) % 12, "m", "A deceptive move: the bass steps up to vi instead of home.")]
        } else if ["7sus4", "9sus4", "sus4", "sus2"].contains(s) {
            out = [(root, s.hasPrefix("7") || s.hasPrefix("9") ? "7" : "", "The suspended note settles onto the 3rd."),
                   (up4, "", "Or keep it suspended and move up a 4th.")]
        } else if s == "m7b5" {
            out = [(up4, "7", "Half-diminished ii goes to V7 in a minor key."), (up4, "7b9", "With a flat 9 for a darker pull.")]
        } else if ["dim", "dim7"].contains(s) {
            out = [((root + 1) % 12, "", "Each note moves a half step into the chord above."), ((root + 1) % 12, "m", "Or into its minor.")]
        } else if ["aug", "maj7#5"].contains(s) {
            out = [(up4, "", "The raised 5th rises a half step to the 3rd of the chord a 4th up."), ((root + 9) % 12, "m", "Or to the relative minor.")]
        } else if type.isMinor {
            out = [(up4, "m", "Up a 4th (i to iv)."), ((root + 7) % 12, "7", "To its dominant (i to V7)."), (up4, "7", "Or as ii, on to V7 (ii to V).")]
        } else {
            out = [(up4, "", "Up a 4th (I to IV)."), ((root + 7) % 12, "", "Up a 5th (I to V)."), ((root + 9) % 12, "m", "To the relative minor (I to vi).")]
        }
        return out.compactMap { r, sym, why in chordType(sym).map { Resolution(root: r, type: $0, why: why) } }
    }
}
