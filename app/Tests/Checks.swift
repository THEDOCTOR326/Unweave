import AVFoundation
import Foundation
import PDFKit

/// App checks that need no window, songs or engine. Run with scripts/test.sh.
@main
struct Checks {
    static func main() {
        var failed = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failed += 1 } }

        // A song.json written by version 0.1 must keep loading: a new required field in Song
        // (or in its settings) would make every existing song fail to load.
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            _ = try JSONIO.decoder.decode(Song.self, from: data)
            check(true, "a song file from version 0.1 still loads")
        } catch {
            check(false, "a song file from version 0.1 still loads: \(error)")
        }

        let p = PlayerEngine()
        p.stepSpeed(by: -0.05); p.stepSpeed(by: -0.05)
        check(p.practice.speed == 0.9, "two steps down from 100% give exactly 90% (\(p.practice.speed))")
        for _ in 0..<40 { p.stepSpeed(by: -0.05) }
        check(p.practice.speed == 0.25, "speed stops at 25% (\(p.practice.speed))")
        p.stepSpeed(by: 0.05, upTo: 0.28)
        check(p.practice.speed == 0.28, "the speed trainer stops at its target (\(p.practice.speed))")

        check(SaveLocation.fileName("AC/DC: Live") == "AC-DC- Live", "a slash or colon in a title doesn't make a folder")

        // "Separate again…" shows a custom choice as it was: every custom choice comes back exactly.
        var wrong: [[StemKind]] = []
        let instruments: [StemKind] = [.drums, .bass, .guitar, .piano]
        for v in 0...2 { for mask in 0..<16 { for kit in [false, true] { for w in [false, true] {
            let picked = Set(instruments.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
            let stems = SeparationSheet.stems(vocalSplit: v, custom: picked, drumKit: kit, winds: w)
            let c = SeparationSheet.customChoice(stems)
            if Set(SeparationSheet.stems(vocalSplit: c.vocalSplit, custom: c.custom, drumKit: c.drumKit, winds: c.winds)) != Set(stems) { wrong.append(stems) }
        } } } }
        check(wrong.isEmpty, "every custom choice is shown again as it was (\(wrong.count) wrong)")
        // YouTube links: one video is accepted, playlists and channels aren't, other streaming sites stay refused.
        func yt(_ s: String) -> Bool { (try? LinkImport.validate(s)).map(LinkImport.isYouTube) ?? false }
        check(yt("https://www.youtube.com/watch?v=aqz-KE-bpKQ"), "a YouTube video link is accepted")
        check(yt("https://youtu.be/aqz-KE-bpKQ") && yt("https://www.youtube.com/shorts/abc123")
              && yt("https://music.youtube.com/watch?v=abc") && yt("https://m.youtube.com/watch?v=abc")
              && yt("https://www.youtube.com/live/abc123"), "youtu.be, Shorts, YouTube Music, mobile and live links are accepted")
        check(yt("https://www.youtube.com/watch?v=abc&list=PL1"), "a video link with a playlist attached is accepted")
        for s in ["https://www.youtube.com/playlist?list=PL1", "https://www.youtube.com/@someone",
                  "https://www.youtube.com/", "https://www.youtube.com/watch", "https://youtu.be/"] {
            check((try? LinkImport.validate(s)) == nil, "\(s) is refused as not one video")
        }
        check((try? LinkImport.validate("https://open.spotify.com/track/1")) == nil, "Spotify is still refused")
        check((try? LinkImport.validate("https://example.com/a.mp3")).map(LinkImport.isYouTube) == false, "a direct file link is not YouTube")

        // Saved copies of a whole song: safe file names, and a second copy never overwrites the first.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appendingPathComponent("src.wav")
        if let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2),
           let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 22050),
           let f = try? AVAudioFile(forWriting: wav, settings: fmt.settings) {
            buf.frameLength = 22050
            try? f.write(from: buf)
        }
        let a = try? Exporter.saveCopy(of: wav, title: "AC/DC: Live", format: .alac, in: dir)
        let b = try? Exporter.saveCopy(of: wav, title: "AC/DC: Live", format: .alac, in: dir)
        check(a?.lastPathComponent == "AC-DC- Live.m4a" && b?.lastPathComponent == "AC-DC- Live 2.m4a",
              "saved copies get safe names and never overwrite (\(a?.lastPathComponent ?? "-"), \(b?.lastPathComponent ?? "-"))")
        try? FileManager.default.removeItem(at: dir)

        UserDefaults.standard.removeObject(forKey: "downloadFormat")
        UserDefaults.standard.removeObject(forKey: "downloadFolder")
        check(DownloadSettings.format == .alac, "downloads are saved as Apple Lossless by default")
        check(SaveLocation.testFolder != nil || DownloadSettings.folder.lastPathComponent == "Downloads",
              "downloads go to the Downloads folder by default")

        // A cancelled engine download stops at once: the row's X and Delete rely on it. The engine fetches
        // from a local listener that accepts and never answers, so only a cancel can end it early.
        if let python = EngineClient.python {
            // listens on a free port and never accepts, so a connection waits until yt-dlp gives up (20 s)
            let listener = Process(), portPipe = Pipe()
            listener.executableURL = python
            listener.arguments = ["-I", "-c", "import socket,time; s=socket.socket(); s.bind(('127.0.0.1',0)); s.listen(8); "
                                  + "print(s.getsockname()[1], flush=True); time.sleep(60)"]
            listener.standardOutput = portPipe
            try? listener.run()
            let port = String(decoding: portPipe.fileHandleForReading.availableData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let job = Task.detached { () -> String in
                do {
                    _ = try await EngineClient().run(["fetch", "--url", "http://127.0.0.1:\(port)/a.mp3", "--out", out.path]) { _ in }
                    return "finished"
                } catch is CancellationError { return "cancelled" } catch { return "error: \(error.localizedDescription.prefix(80))" }
            }
            Thread.sleep(forTimeInterval: 3)
            job.cancel()
            let sem = DispatchSemaphore(value: 0)
            var result = ""
            Task.detached { result = await job.value; sem.signal() }
            let inTime = sem.wait(timeout: .now() + 8) == .success
            listener.terminate()
            try? FileManager.default.removeItem(at: out)
            check(inTime && result == "cancelled", "a cancelled engine download stops at once (\(inTime ? result : "still running after 8 s"))")
        }

        // Guitar theory: spelling, chord shapes, naming chords, positions, CAGED, numerals, triads.
        let std = Guitar.standard
        let majorScale = Guitar.scale("Major (Ionian)"), naturalMinor = Guitar.scale("Natural minor (Aeolian)")
        check(Guitar.scales.count == 14 && Guitar.chordTypes.count == 42, "14 scales and 42 chord types")
        check(Guitar.spell(root: 0, degrees: Guitar.scale("Dorian").degrees) == ["C", "D", "Eb", "F", "G", "A", "Bb"], "C Dorian is spelled with Eb and Bb")
        check(Guitar.spell(root: 6, degrees: majorScale.degrees).last == "E#", "F# major spells its 7th as E#")
        check(Guitar.spell(root: 1, degrees: naturalMinor.degrees).first == "C#", "the minor key on C#/Db reads as C# minor")
        check(Guitar.spell(root: 5, degrees: majorScale.degrees)[3] == "Bb", "F major has Bb, not A#")
        var noShape: [String] = [], badShape: [String] = []
        for root in [0, 6, 10] {
            for t in Guitar.chordTypes {
                let tones = Set(t.degrees.map { (root + Guitar.semitones($0)) % 12 })
                let needed = Set(t.degrees.filter { !t.optional.contains($0) }.map { (root + Guitar.semitones($0)) % 12 })
                let shapes = Guitar.voicings(root: root, type: t, tuning: std)
                if shapes.isEmpty { noShape.append(Guitar.rootNames[root] + t.symbol) }
                for v in shapes {
                    let played = v.frets.enumerated().filter { $0.element >= 0 }.map { (std.notes[$0.offset] + $0.element) }
                    let pcs = Set(played.map { $0 % 12 })
                    let fretted = v.frets.filter { $0 > 0 }
                    let ok = pcs.isSubset(of: tones) && needed.isSubset(of: pcs) && played.min().map { $0 % 12 } == root
                        && (fretted.max() ?? 0) - (fretted.min() ?? 0) <= 3 && (v.fingers.max() ?? 0) <= 4
                    if !ok { badShape.append("\(Guitar.rootNames[root])\(t.symbol) \(v.frets)") }
                }
            }
        }
        check(noShape.isEmpty, "every chord type has a shape in standard tuning (missing: \(noShape.prefix(6)))")
        check(badShape.isEmpty, "every shape plays only its chord, root in the bass, within reach (\(badShape.prefix(4)))")
        check(Guitar.voicings(root: 0, type: Guitar.chordType("")!, tuning: std).contains { $0.frets == [-1, 3, 2, 0, 1, 0] }, "C major includes the open C shape")
        func named(_ frets: [Int]) -> String { Guitar.identify(frets: frets, tuning: std).first?.name ?? "-" }
        let idCases: [([Int], String)] = [([-1, 3, 2, 0, 1, 0], "C"), ([0, 3, 2, 0, 1, 0], "C/E"), ([-1, -1, 0, 2, 1, 2], "D7"),
                                          ([-1, 0, 2, 0, 1, 0], "Am7"), ([3, -1, 3, 4, 3, -1], "G7"), ([-1, 3, 2, 3, 3, -1], "C9"),
                                          ([1, 3, 3, 2, 1, 1], "F"), ([-1, 2, 1, 2, 0, 2], "B7")]
        for (frets, want) in idCases { check(named(frets) == want, "\(frets) is named \(want) (got \(named(frets)))") }
        func cells(_ notes: [Guitar.FretNote]) -> Set<String> { Set(notes.map { "\($0.string):\($0.fret)" }) }
        check(cells(Guitar.position(root: 9, scale: Guitar.scale("Minor pentatonic"), tuning: std, index: 0, style: .box))
              == ["0:5", "0:8", "1:5", "1:7", "2:5", "2:7", "3:5", "3:7", "4:5", "4:8", "5:5", "5:8"], "A minor pentatonic box 1 is the standard box at the 5th fret")
        check(cells(Guitar.position(root: 9, scale: naturalMinor, tuning: std, index: 0, style: .box))
              == ["0:5", "0:7", "0:8", "1:5", "1:7", "1:8", "2:5", "2:7", "3:4", "3:5", "3:7", "4:5", "4:6", "4:8", "5:5", "5:7", "5:8"], "A minor position 1 is the standard shape")
        check(Guitar.position(root: 0, scale: majorScale, tuning: std, index: 0, style: .threePerString).count == 18, "3-notes-per-string positions have 18 notes")
        let shapes = Guitar.caged(root: 0, minor: false, tuning: std)
        check(shapes.map(\.letter) == ["C", "A", "G", "E", "D"] && shapes.first?.frets == [-1, 3, 2, 0, 1, 0], "C major's CAGED shapes run C-A-G-E-D from the open C")
        check(Guitar.caged(root: 9, minor: true, tuning: std).first { $0.letter == "A" }?.frets == [-1, 0, 2, 2, 1, 0], "A minor's A shape is the open Am")
        check(Guitar.chordName(numeral: "ii7", key: 0) == "Dm7" && Guitar.chordName(numeral: "bVII", key: 0) == "Bb"
              && Guitar.chordName(numeral: "iiø7", key: 0) == "Dm7b5" && Guitar.chordName(numeral: "V7", key: 7) == "D7", "Roman numerals become chords in a key")
        check(Guitar.diatonicTriads(root: 0, scale: majorScale).map(\.numeral) == ["I", "ii", "iii", "IV", "V", "vi", "vii°"], "triads in C major")
        check(Guitar.diatonicTriads(root: 9, scale: naturalMinor).map(\.numeral) == ["i", "ii°", "bIII", "iv", "v", "bVI", "bVII"], "triads in A minor")
        check(Guitar.library.allSatisfy { p in p.numerals.allSatisfy { Guitar.chordName(numeral: $0, key: 0) != nil } } && Guitar.library.count >= 40,
              "every built-in progression reads (\(Guitar.library.count) of them)")

        let openShapes: [(String, Int, String, [Int])] = [("C", 0, "", [-1, 3, 2, 0, 1, 0]), ("A", 9, "", [-1, 0, 2, 2, 2, 0]), ("G", 7, "", [3, 2, 0, 0, 0, 3]),
                                                          ("E", 4, "", [0, 2, 2, 1, 0, 0]), ("D", 2, "", [-1, -1, 0, 2, 3, 2]), ("Am", 9, "m", [-1, 0, 2, 2, 1, 0]),
                                                          ("Em", 4, "m", [0, 2, 2, 0, 0, 0]), ("Dm", 2, "m", [-1, -1, 0, 2, 3, 1])]
        for (name, root, symbol, frets) in openShapes {
            let first = Guitar.voicings(root: root, type: Guitar.chordType(symbol)!, tuning: std, limit: 1).first?.frets
            check(first == frets, "the first shape offered for \(name) is the open chord (got \(first ?? []))")
        }
        let fingerCases: [([Int], [Int], Int?)] = [([-1, -1, 0, 2, 3, 2], [0, 0, 0, 1, 3, 2], nil), ([0, 2, 2, 1, 0, 0], [0, 2, 3, 1, 0, 0], nil),
                                                   ([-1, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0], nil), ([-1, 0, 2, 2, 2, 0], [0, 0, 1, 2, 3, 0], nil),
                                                   ([1, 3, 3, 2, 1, 1], [1, 3, 4, 2, 1, 1], 1), ([2, 4, 4, 2, 2, 2], [1, 3, 4, 1, 1, 1], 2),
                                                   ([-1, 3, 5, 5, 5, 3], [0, 1, 2, 3, 4, 1], 3)]
        for (frets, want, barre) in fingerCases {
            let got = Guitar.fingering(frets)
            check(got?.fingers == want && got?.barre == barre, "\(frets) is fingered \(want) (got \(got?.fingers ?? []))")
        }
        check(!Guitar.identify(frets: [-1, 3, 2, 0, 1, 0], tuning: std).contains { $0.missing.contains("1") }, "a plain C chord isn't also offered as chords missing their root")
        check(Guitar.identify(frets: [-1, -1, 2, 3, 3, -1], tuning: std).contains { $0.name.hasPrefix("C") && $0.missing.contains("1") }, "rootless chords are still offered when nothing fits exactly")

        // Guitar sound: the Mac's built-in instruments play, and the metronome counts odd meters right.
        func renderPeak(_ load: (AVAudioUnitSampler) throws -> Void, key: UInt8) -> Float {
            let e = AVAudioEngine(), s = AVAudioUnitSampler()
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
            do {
                try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
                e.attach(s); e.connect(s, to: e.mainMixerNode, format: fmt)
                try load(s); try e.start()
                s.startNote(key, withVelocity: 110, onChannel: 0)
                let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 4096)!
                var peak: Float = 0
                for _ in 0..<8 { _ = try e.renderOffline(4096, to: buf); for i in 0..<Int(buf.frameLength) { peak = max(peak, abs(buf.floatChannelData![0][i])) } }
                e.stop()
                return peak
            } catch { print("render failed: \(error)"); return 0 }
        }
        check(GuitarSound.Voice.allCases.allSatisfy { v in renderPeak({ try GuitarSound.load($0, voice: v) }, key: 52) > 0.01 }, "every built-in guitar voice makes a sound")
        check(renderPeak({ try GuitarSound.loadClick($0) }, key: GuitarSound.clickKeys.strong) > 0.01, "the metronome click makes a sound")
        let seven = GuitarSound.clicks(meter: GuitarSound.meters.first { $0.name == "7/8" }!, subdivision: 1, accents: true)
        check(seven.map(\.level) == [.strong, .weak, .medium, .weak, .medium, .weak, .weak], "7/8 is counted 2+2+3")
        let eighths = GuitarSound.clicks(meter: GuitarSound.meters.first { $0.name == "4/4" }!, subdivision: 2, accents: false)
        check(eighths.map(\.beat) == [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5] && eighths.filter { $0.level == .sub }.count == 4 && !eighths.contains { $0.level == .strong }, "4/4 in eighths, accents off")
        let prog = GuitarSound.strums(chords: [[48, 52, 55, 60, 64], [45, 52, 57, 60, 64]], beatsPerChord: 4)
        check(prog.filter { $0.beat < 0.5 }.map(\.key) == [48, 52, 55, 60, 64] && prog.contains { $0.beat >= 4 && $0.beat < 4.5 && $0.key == 45 } && prog.allSatisfy { $0.beat < 8 },
              "a progression strums each chord low to high on its own bar")

        // Guitar practice and song link.
        var roundTrip = 0
        for k in [0, 5, 6, 10] { for r in 0..<12 { for t in Guitar.chordTypes {
            let n = Guitar.numeral(root: r, type: t, key: k)
            if let c = Guitar.chord(numeral: n, key: k), c.root == r, c.type == t { roundTrip += 1 } else { print("  numeral \(n) for \(Guitar.rootNames[r])\(t.symbol) in \(k) read back wrong") }
        }}}
        check(roundTrip == 4 * 12 * Guitar.chordTypes.count, "every chord in every key writes as a numeral and reads back")
        check(Guitar.numeral(root: 9, type: Guitar.chordType("m")!, key: 0) == "vi" && Guitar.numeral(root: 11, type: Guitar.chordType("m7b5")!, key: 0) == "viiø7"
              && Guitar.numeral(root: 10, type: Guitar.chordType("")!, key: 0) == "bVII", "numerals read the usual way (vi, viiø7, bVII)")
        let spans = [("C", 0, "maj"), ("C", 0, "maj"), ("G", 7, "maj"), ("N.C.", -1, ""), ("Am", 9, "min"), ("F", 5, "maj"), ("F", 5, "maj"), ("G7", 7, "7")]
            .enumerated().map { i, c in ChordSpan(start: Double(i), end: Double(i + 1), label: c.0, root: c.1 < 0 ? nil : c.1, quality: c.1 < 0 ? nil : c.2) }
        let fromSong = GuitarModel.progression(from: spans, key: 0, title: "Test")
        check(fromSong?.numerals == ["I", "V", "vi", "IV", "V7"], "a song's chords become a progression, repeats merged (\(fromSong?.numerals ?? []))")
        let days: Set<String> = ["2026-12-17", "2026-12-18", "2026-12-19"]
        check(GuitarProgress.streak(days: days, today: "2026-12-19") == 3 && GuitarProgress.streak(days: days, today: "2026-12-20") == 3
              && GuitarProgress.streak(days: days, today: "2026-12-21") == 0 && GuitarProgress.streak(days: ["2026-12-15", "2026-12-17", "2026-12-18"], today: "2026-12-18") == 2,
              "the practice streak counts days in a row, and survives until the end of the next day")
        var rng = SystemRandomNumberGenerator()
        var drillOK = true
        for kind in GuitarDrill.Kind.allCases { for level in 1...3 { for _ in 0..<150 {
            let q = GuitarDrill.question(kind, level: level, tuning: std, frets: 22, using: &rng)
            let pc = (std.notes[q.string] + q.fret) % 12
            let maxFret = level == 1 ? 5 : (level == 2 ? 12 : 22)
            if q.fret < 0 || q.fret > maxFret || pc != q.pc || (level == 1 && !Guitar.letterPC.contains(pc))
                || (kind == .nameNote && (q.choices.count != 4 || Set(q.choices).count != 4 || !q.choices.contains(pc))) { drillOK = false }
        }}}
        check(drillOK, "drill questions stay inside their level (level 1: natural notes, frets 0-5)")
        let major = Set(majorScale.degrees.map { Guitar.semitones($0) % 12 })
        var badExercises: [String] = []
        for e in GuitarExercise.all {
            let notes = e.notes(0, std)
            let pcs = Set(notes.map { (std.notes[$0.string] + $0.fret) % 12 })
            if notes.isEmpty || notes.contains(where: { $0.fret < 0 || $0.fret > 15 }) || (e.inKey && !pcs.isSubset(of: major)) { badExercises.append(e.name) }
        }
        check(GuitarExercise.all.count >= 15 && Set(GuitarExercise.all.map(\.group)).count == 4 && badExercises.isEmpty, "exercises stay on the neck and in key (\(badExercises))")

        // Scales for a song: the key gives the list, the song's chords give the order.
        func chordSpans(_ cs: [(Int, String)]) -> [ChordSpan] {
            cs.enumerated().map { i, c in ChordSpan(start: Double(i), end: Double(i + 1), label: "", root: c.0, quality: c.1) }
        }
        let popC = GuitarModel.songNotes(chordSpans([(0, "maj"), (7, "maj"), (9, "min"), (5, "maj")]))
        check(popC == [0, 2, 4, 5, 7, 9, 11], "a song's chord notes are read from its chords (got \(popC.sorted()))")
        check(GuitarModel.songNotes([ChordSpan(start: 0, end: 1, label: "N", root: nil, quality: nil)]).isEmpty, "a gap with no chord adds no notes")
        let inC = Guitar.suggestedScales(root: 0, minor: false, songNotes: popC)
        check(inC.map { "\(Guitar.rootNames[$0.root]) \($0.scale.name)" } == ["C Major (Ionian)", "C Major pentatonic", "A Minor pentatonic", "A Blues", "C Mixolydian", "C Lydian"],
              "a major-key song gets its scales in order (got \(inC.map { "\(Guitar.rootNames[$0.root]) \($0.scale.name)" }))")
        check(inC.map(\.outside) == [[], [], [], [3], [10], [6]], "each scale names its notes outside the song's chords (got \(inC.map(\.outside)))")
        let minorPop = GuitarModel.songNotes(chordSpans([(9, "min"), (5, "maj"), (0, "maj"), (7, "maj")]))
        let inAm = Guitar.suggestedScales(root: 9, minor: true, songNotes: minorPop)
        check(inAm.map(\.scale.name) == ["Natural minor (Aeolian)", "Minor pentatonic", "Blues", "Dorian", "Harmonic minor", "Phrygian", "Melodic minor"],
              "a minor-key song gets its scales in order (got \(inAm.map(\.scale.name)))")
        let dorianSong = GuitarModel.songNotes(chordSpans([(9, "min"), (2, "maj"), (7, "maj"), (4, "min")]))
        check(Guitar.suggestedScales(root: 9, minor: true, songNotes: dorianSong).prefix(2).map(\.scale.name) == ["Minor pentatonic", "Dorian"],
              "a minor song with a major IV puts Dorian ahead of natural minor")
        let noChords = Guitar.suggestedScales(root: 9, minor: true, songNotes: [])
        check(noChords.first?.scale.name == "Natural minor (Aeolian)" && noChords.allSatisfy { $0.outside.isEmpty }, "without chords the list stays in its usual order")

        // Bass: 4 or 5 strings, an octave below the guitar's low strings.
        check(Guitar.bassTuning(strings: 4).notes == [28, 33, 38, 43], "a 4-string bass is E A D G")
        check(Guitar.bassTuning(strings: 5).notes == [23, 28, 33, 38, 43], "a 5-string bass adds a low B")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("bass-check-\(UUID()).json")
        let gm = GuitarModel(file: scratch)
        check(gm.tuning.notes == Guitar.standard.notes, "the guitar is the default instrument")
        gm.settings.instrument = .bass
        check(gm.tuning.notes == [28, 33, 38, 43] && gm.pitch(0, 3) == 31, "switching to bass uses the 4-string tuning (got \(gm.tuning.notes))")
        gm.settings.bassStrings = 5
        check(gm.tuning.notes.count == 5 && gm.pitch(0, 0) == 23, "5 strings adds the low B")
        gm.section = .caged
        gm.settings.instrument = .guitar
        gm.settings.instrument = .bass
        check(gm.section == .scales, "switching to bass leaves CAGED, which is guitar-only")
        check(!GuitarSection.groups(for: .bass).flatMap(\.1).contains(.caged) && GuitarSection.groups(for: .guitar).flatMap(\.1).contains(.caged),
              "the bass sidebar has no CAGED row")
        check(GuitarModel(file: scratch).tuning.notes.count == 5, "the bass choice is saved")
        gm.settings.instrument = .guitar
        check(gm.bestKey("Name the Note|1") == "Name the Note|1", "guitar bests keep their old names")
        gm.settings.instrument = .bass
        check(gm.bestKey("Name the Note|1") == "Name the Note|1|bass", "bass bests are kept apart from guitar's")

        // a save file that can't be read is set aside, never silently replaced
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("unreadable-\(UUID()).json")
        try? Data("{ not json".utf8).write(to: bad)
        check(JSONIO.readOrSetAside([Setlist].self, from: bad) == nil
              && !FileManager.default.fileExists(atPath: bad.path)
              && FileManager.default.fileExists(atPath: bad.appendingPathExtension("unreadable").path),
              "an unreadable save file is moved aside before starting fresh")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).json")
        check(JSONIO.readOrSetAside([Setlist].self, from: missing) == nil
              && !FileManager.default.fileExists(atPath: missing.appendingPathExtension("unreadable").path),
              "a save file that isn't there yet is simply empty")

        // maps keep the tuning they were drawn on; maps saved before that are guitar maps
        let oldMap = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","dots":[{"string":0,"fret":3,"colour":0}],"muted":[],"vertical":false,"lastFret":12,"labels":"Note names","root":0}"#
        let decoded = try? JSONIO.decoder.decode(GuitarMap.self, from: Data(oldMap.utf8))
        check(decoded != nil && decoded!.tuning == nil, "a map saved before maps kept a tuning still loads, as a guitar map")
        try? FileManager.default.removeItem(at: scratch)
        let oldJSON = #"{"bpm":80,"frets":15,"labels":"Note names","leftHanded":false,"tuning":{"name":"Drop D","notes":[38,45,50,55,59,64]},"voice":"Nylon-string"}"#
        let old = try? JSONDecoder().decode(GuitarSettings.self, from: Data(oldJSON.utf8))
        check(old?.tuning.name == "Drop D" && old?.voice == .nylon && old?.instrument == .guitar && old?.bassStrings == 4,
              "settings saved before bass existed still load")
        let bassC = Guitar.voicings(root: 0, type: Guitar.chordTypes[0], tuning: Guitar.bassTuning(strings: 4))
        check(!bassC.isEmpty && bassC.allSatisfy { $0.pitches(Guitar.bassTuning(strings: 4)).min()! % 12 == 0 }, "bass gets C arpeggio shapes with C lowest")
        for n in [4, 5] {
            let t = Guitar.bassTuning(strings: n), sh = ChordTheory.bassShape(root: 9, quality: "min", strings: n)
            let pcs = zip(t.notes, sh.frets).filter { $0.1 >= 0 }.map { $0.0 + $0.1 }
            check(sh.frets.count == n && pcs.min().map { $0 % 12 } == 9 && Set(pcs.map { $0 % 12 }) == [9, 0, 4], "the player's \(n)-string bass diagram plays Am with A lowest")
        }

        // First-launch engine setup (EngineSetup)
        do {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("setup-\(UUID())")
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let req = tmp.appendingPathComponent("requirements.txt")
            try? Data("torch==2.15.0\n".utf8).write(to: req)
            let a = EngineSetup.stamp(version: "0.1.0", files: [req])
            check(a == EngineSetup.stamp(version: "0.1.0", files: [req]), "the setup stamp is the same when nothing changed")
            try? Data("torch==2.15.1\n".utf8).write(to: req)
            check(a != EngineSetup.stamp(version: "0.1.0", files: [req]), "the setup stamp changes when the requirements change")
            check(a != EngineSetup.stamp(version: "0.2.0", files: [req]) , "the setup stamp changes with the version")

            let gb: Int64 = 1_000_000_000
            check(EngineSetup.blocker(arch: "x86_64", freeBytes: 10 * gb) == "Unweave needs a Mac with Apple silicon (M1 or later).",
                  "an Intel Mac is told it needs Apple silicon")
            check(EngineSetup.blocker(arch: "arm64", freeBytes: 3 * gb) == "Unweave needs about 4 GB of free space to set itself up. Free some space and choose Retry.",
                  "a full disk is told to free space")
            check(EngineSetup.blocker(arch: "arm64", freeBytes: 5 * gb) == nil, "an Apple silicon Mac with space can set up")

            let stampFile = tmp.appendingPathComponent("installed.txt")
            check(EngineSetup.needed(stampFile: stampFile, current: "x", pythonExists: true), "setup runs when it never ran")
            try? Data("x".utf8).write(to: stampFile)
            check(!EngineSetup.needed(stampFile: stampFile, current: "x", pythonExists: true), "setup doesn't run again for the same version")
            check(EngineSetup.needed(stampFile: stampFile, current: "y", pythonExists: true), "setup runs again for a new version")
            check(EngineSetup.needed(stampFile: stampFile, current: "x", pythonExists: false), "setup runs again when Python is gone")

            // A downloaded app's files carry the quarantine flag; the copied uv must not, or macOS blocks it.
            let src = tmp.appendingPathComponent("uv-src"), dst = tmp.appendingPathComponent("bin/uv")
            try? Data("#!/bin/sh\necho ok\n".utf8).write(to: src)
            _ = "0083;00000000;Safari;".withCString { v in setxattr(src.path, "com.apple.quarantine", v, strlen(v), 0, 0) }
            try? FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data("old".utf8).write(to: dst)
            do { try EngineSetup.installUV(from: src, to: dst) } catch { check(false, "installUV: \(error)") }
            check(getxattr(dst.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 && FileManager.default.isExecutableFile(atPath: dst.path)
                  && (try? String(contentsOf: dst, encoding: .utf8))?.contains("echo ok") == true,
                  "the copied uv replaces the old one, runs, and has no quarantine flag")
            check(EngineSetup.failureReason(lastError: "error: unexpected argument '--x' found", lastLine: "For more information, try '--help'.", status: 2)
                  == "error: unexpected argument '--x' found", "a failed setup shows the tool's error line, not its last line")
            check(EngineSetup.failureReason(lastError: nil, lastLine: "", status: 9) == "Setup stopped (code 9).", "a silent failure shows its exit code")
            let offline = EngineSetupModel()
            offline.phase = .failed("network unreachable")
            offline.later()
            check(!offline.visible, "Later puts a failed update aside so the old engine can still be used")
            // The stamp covers the engine code too, so a changed engine is always copied out again.
            let eng = tmp.appendingPathComponent("engine")
            try? FileManager.default.createDirectory(at: eng.appendingPathComponent("stemengine"), withIntermediateDirectories: true)
            for f in ["requirements.txt", "requirements-nodeps.txt", "setup_engine.sh", "stemengine/cli.py"] {
                try? Data("v1\n".utf8).write(to: eng.appendingPathComponent(f))
            }
            let before = EngineSetup.currentStamp(engine: eng)
            try? Data("v2\n".utf8).write(to: eng.appendingPathComponent("stemengine/cli.py"))
            check(before != EngineSetup.currentStamp(engine: eng), "the setup stamp changes when the engine code changes")

            // Setup ignores the person's own uv settings and keeps uv's downloads and Python inside Unweave's folder.
            let home = tmp.appendingPathComponent("Engine")
            let env = EngineSetup.environment(base: ["PATH": "/usr/bin", "UV_PYTHON_PREFERENCE": "only-system"],
                                              engine: eng, uv: "/x/uv", home: home)
            check(env["UV_NO_CONFIG"] == "1" && env["UV_PYTHON_PREFERENCE"] == nil && env["PATH"] == "/usr/bin"
                  && env["UV_CACHE_DIR"] == home.appendingPathComponent("cache").path
                  && env["UV_PYTHON_INSTALL_DIR"] == home.appendingPathComponent("python").path
                  && env["UNWEAVE_UV"] == "/x/uv" && env["UNWEAVE_ENGINE_HOME"] == home.path,
                  "setup's environment drops the person's uv settings and keeps uv's files in the engine folder")

            // Jobs wait while setup runs, and carry on when it ends or is put aside.
            let held = EngineSetupModel()
            var resumed = false
            held.onFinish = { resumed = true }
            held.phase = .running(step: "installing", line: "")
            let wasBusy = held.busy
            held.phase = .failed("offline")
            held.later()
            check(wasBusy && !held.busy && resumed, "setup holds jobs while it runs and lets them go when put aside")

            // The last thing setup prints is the reason it failed, even without a final newline.
            let fake = tmp.appendingPathComponent("fake-engine")
            try? FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
            try? Data("for i in {1..3000}; do echo \"line $i\"; done\nprintf 'error: the real reason'\nexit 1\n".utf8)
                .write(to: fake.appendingPathComponent("setup_engine.sh"))
            let run = EngineSetupModel()
            run.start(engine: fake, uv: nil)
            let deadline = Date().addingTimeInterval(20)
            while run.busy, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            check(run.phase == .failed("error: the real reason"), "setup shows the error it printed last (got \(run.phase))")
            try? FileManager.default.removeItem(at: tmp)
        }

        // Appearance and colour roles: Light, Dark or Match Mac, and text that reads in both modes.
        do {
            let d = UserDefaults.standard
            d.removeObject(forKey: Appearance.key)
            check(Appearance.saved == .light, "with no saved choice the app is light")
            d.set("dark", forKey: Appearance.key);   check(Appearance.saved == .dark, "a saved Dark is kept")
            d.set("sepia", forKey: Appearance.key);  check(Appearance.saved == .light, "an unknown saved value falls back to Light")
            d.removeObject(forKey: Appearance.key)
            check(Appearance.light.nsAppearance?.name == .aqua && Appearance.dark.nsAppearance?.name == .darkAqua
                  && Appearance.system.nsAppearance == nil, "each choice maps to the right macOS appearance")
            check(Appearance.allCases.map(\.title) == ["Light", "Dark", "Match Mac"], "the choices read Light, Dark, Match Mac")
            for dark in [false, true] {
                for (fn, fg) in [("text", Palette.text), ("secondary text", Palette.muted)] {
                    for (bn, bg) in [("content", Palette.bg), ("panel", Palette.surface), ("control", Palette.raised)] {
                        let r = Contrast.ratio(Palette.rgb(fg, dark: dark), Palette.rgb(bg, dark: dark))
                        check(r >= 4.5, "\(fn) on \(bn) reads in \(dark ? "dark" : "light") (\(String(format: "%.1f", r)):1)")
                    }
                }
            }
            check(Palette.rgb(Palette.bg, dark: false) != Palette.rgb(Palette.bg, dark: true), "the background changes with the mode")
            check(Contrast.darkTextReadsBetter(on: (1.0, 0.8, 0.0)) && !Contrast.darkTextReadsBetter(on: (0.0, 0.48, 1.0)),
                  "black text on yellow, white text on blue")
        }

        // Fretboard note colours stay told apart in light and in dark.
        do {
            let roles = [("root", Palette.fretRoot), ("third", Palette.fretThird), ("fifth", Palette.fretFifth), ("seventh", Palette.fretSeventh)]
            for dark in [false, true] {
                for i in 0..<roles.count { for j in (i + 1)..<roles.count {
                    let a = Palette.rgb(roles[i].1, dark: dark), b = Palette.rgb(roles[j].1, dark: dark)
                    let d0: Double = abs(a.0 - b.0), d1: Double = abs(a.1 - b.1), d2: Double = abs(a.2 - b.2)
                    let mode = dark ? "dark" : "light"
                    check(d0 + d1 + d2 >= 0.45, "fretboard \(roles[i].0) and \(roles[j].0) look different in \(mode)")
                } }
            }
        }

        check(PartGlyph.of(.kick) == .drums && PartGlyph.of(.cymbals) == .drums && PartGlyph.of(.bass) == .bass
              && PartGlyph.of(.guitar) == .guitar && PartGlyph.of(.vocals) == nil, "drums, bass and guitar get their own icons")

        // Words in success, error and fretboard-dot colours read in both modes.
        do {
            for dark in [false, true] {
                let mode = dark ? "dark" : "light"
                for (fn, fg) in [("success text", Palette.success), ("error text", Palette.danger)] {
                    for (bn, bg) in [("content", Palette.bg), ("panel", Palette.surface)] {
                        let r = Contrast.ratio(Palette.rgb(fg, dark: dark), Palette.rgb(bg, dark: dark))
                        check(r >= 4.5, "\(fn) on \(bn) reads in \(mode) (\(String(format: "%.1f", r)):1)")
                    }
                }
                let dots = [Palette.fretRoot, Palette.fretThird, Palette.fretFifth, Palette.fretSeventh, Palette.fretOther] + Palette.fretExtra
                for (i, dot) in dots.enumerated() {
                    let c = Palette.rgb(dot, dark: dark)
                    let ink: (Double, Double, Double) = GuitarColours.inkIsBlack(on: c) ? (0, 0, 0) : (1, 1, 1)
                    let r = Contrast.ratio(ink, c)
                    check(r >= 4.5, "note names on fretboard dot \(i) read in \(mode) (\(String(format: "%.1f", r)):1)")
                }
            }
        }

        // Words in the accent colour read on panels whatever accent the Mac uses, and a blue accent stays blue.
        do {
            for dark in [false, true] {
                let panel = Palette.rgb(Palette.surface, dark: dark)
                let accents: [(String, (Double, Double, Double))] = [("blue", (0.0, 0.48, 1.0)), ("yellow", (1.0, 0.8, 0.0)), ("graphite", (0.55, 0.55, 0.57))]
                for (an, a) in accents {
                    let r = Contrast.ratio(Palette.readableText(a, on: panel, dark: dark), panel)
                    check(r >= 4.5, "a \(an) accent's words read on panels in \(dark ? "dark" : "light") (\(String(format: "%.1f", r)):1)")
                }
            }
            let blue = Palette.readableText((0.0, 0.48, 1.0), on: Palette.rgb(Palette.surface, dark: false), dark: false)
            check(blue.2 > blue.0 && blue.2 > blue.1, "a blue accent's words stay blue")
        }

        // Clicking a chord, lyric line, section or marker shows that one, not the one before it:
        // the playhead never lands before the time clicked, and never past the song's last sample.
        do {
            let sr = 44100.0, duration = 180.0
            var early: [Double] = []
            // beat-tracker times (hop 512 at 22.05 kHz), plus awkward decimals
            let times = (1..<4000).map { Double($0) * 512 / 22050 } + [12.3456789, 0.1, 61.07, 99.999999, 1.0 / 3]
            for t in times where Double(PlayerEngine.seekFrame(t, duration: duration, sr: sr)) / sr < t { early.append(t) }
            check(early.isEmpty, "a seek never lands before the time clicked (\(early.count) of \(times.count) early, e.g. \(early.first ?? 0))")
            check(PlayerEngine.seekFrame(duration, duration: duration, sr: sr) == Int(duration * sr), "a seek to the end lands on the last sample")
            check(PlayerEngine.seekFrame(-3, duration: duration, sr: sr) == 0, "a seek before the start lands on the first sample")
        }

        // Song report: chords over the words where they change, made-up test lyrics.
        do {
            func span(_ s: Double, _ e: Double, _ root: Int?, _ q: String?) -> ChordSpan { ChordSpan(start: s, end: e, label: "", root: root, quality: q) }
            func word(_ s: Double, _ e: Double, _ t: String) -> LyricWord { LyricWord(start: s, end: e, text: t) }
            let key = KeyInfo(tonic: "C", root: 0, mode: "major", confidence: 0.9)
            let song = Analysis(duration: 24, bpm: 60, beatsPerBar: 4, beats: [], downbeats: [0, 4, 8, 12, 16, 20], key: key,
                                chords: [span(0, 4, 0, "maj"), span(4, 8, 7, "maj"), span(8, 12, 9, "min"), span(12, 16, 5, "maj"),
                                         span(16, 20, 0, "maj"), span(20, 24, 7, "maj")],
                                sections: [SectionSpan(start: 0, end: 13, label: "Verse"), SectionSpan(start: 13, end: 24, label: "Outro")])
            let o = ChordChart.Options(level: .full)
            let timed = Lyrics(language: "en", edited: false, lines: [
                LyricLine(start: 0.5, end: 5, text: "Hello bright morning sun", words: [word(0.5, 1.2, "Hello"), word(1.5, 2.4, "bright"), word(2.8, 4.1, "morning"), word(4.3, 5.0, "sun")]),
                LyricLine(start: 8.2, end: 13, text: "Over the quiet hill", words: [word(8.3, 8.8, "Over"), word(8.9, 9.1, "the"), word(9.2, 10, "quiet"), word(12.2, 13, "hill")]),
            ])
            let rows = ChordSheet.rows(song, lyrics: timed, chords: song.chords, options: o)
            let want: [ChordSheet.Row] = [.heading("Verse"),
                                          .lyric(chords: "C                    G", words: "Hello bright morning sun"),
                                          .lyric(chords: "Am             F", words: "Over the quiet hill"),
                                          .heading("Outro"), .bars("| C    | G    |")]
            check(rows == want, "each chord sits over the word where it changes, with headings and the outro's bars (got \(rows))")

            let held = Lyrics(language: "en", edited: false, lines: [
                LyricLine(start: 0.2, end: 1.5, text: "Still here", words: [word(0.2, 0.6, "Still"), word(0.8, 1.5, "here")]),
                LyricLine(start: 1.8, end: 3.5, text: "Same chord", words: [word(1.8, 2.3, "Same"), word(2.5, 3.5, "chord")]),
            ])
            let heldRows = ChordSheet.rows(song, lyrics: held, chords: song.chords, options: o).filter { if case .lyric = $0 { return true }; return false }
            check(heldRows.count == 2 && heldRows[1] == .lyric(chords: "", words: "Same chord"), "a chord that is still playing isn't written again on the next line (got \(heldRows))")

            let edited = Lyrics(language: "en", edited: true, lines: [
                LyricLine(start: 0.2, end: 1.5, text: "Timed words", words: [word(0.2, 0.6, "Timed"), word(0.8, 1.5, "words")]),
                LyricLine(start: 2, end: 6, text: "one two three four", words: []),
            ])
            let editedRows = ChordSheet.rows(song, lyrics: edited, chords: song.chords, options: o).filter { if case .lyric = $0 { return true }; return false }
            check(editedRows.last == .lyric(chords: "        G", words: "one two three four"), "a line edited by hand gets its chords spread by time across it (got \(editedRows.last.map { "\($0)" } ?? "none"))")

            let pasted = Lyrics(language: nil, edited: true, lines: [LyricLine(start: 0, end: 12, text: "Pasted line one", words: []),
                                                                     LyricLine(start: 12, end: 24, text: "Pasted line two", words: [])])
            let pastedRows = ChordSheet.rows(song, lyrics: pasted, chords: song.chords, options: o)
            var noteFirst = false; if case .note = pastedRows.first { noteFirst = true }
            check(noteFirst && pastedRows.contains(.lyric(chords: "", words: "Pasted line one")) && pastedRows.contains(.bars("| C    | G    | Am   | F    |")),
                  "pasted lyrics (no timing) print without chords, with a note and the bar chart after them")

            let none = ChordSheet.rows(song, lyrics: nil, chords: song.chords, options: o)
            check(none.first == .heading("Verse") && none.contains(.bars("| C    | G    | Am   | F    |")), "a song without lyrics gets the bar-by-bar chart instead")

            let two = Lyrics(language: "en", edited: false, lines: [LyricLine(start: 0, end: 7.9, text: "long", words: [word(0, 7.9, "long")])])
            let twoRows = ChordSheet.rows(song, lyrics: two, chords: song.chords, options: o).filter { if case .lyric = $0 { return true }; return false }
            check(twoRows.first == .lyric(chords: "C G", words: "long"), "two chords on one word don't overlap (got \(twoRows))")

            var quiet = song; quiet.chords.insert(span(0, 0.4, nil, nil), at: 0); quiet.chords[1].start = 0.4
            let quietRows = ChordSheet.rows(quiet, lyrics: timed, chords: quiet.chords, options: o).filter { if case .lyric = $0 { return true }; return false }
            check(quietRows.first == .lyric(chords: "C                    G", words: "Hello bright morning sun"),
                  "the silence before the music isn't written as N.C. over the first line (got \(quietRows.first.map { "\($0)" } ?? "none"))")

            let longWords = (0..<30).map { word(Double($0) * 0.13, Double($0) * 0.13 + 0.1, "word\($0)") }
            let wide = Lyrics(language: "en", edited: false, lines: [LyricLine(start: 0, end: 3.9, text: "", words: longWords)])
            let wideRows = ChordSheet.rows(song, lyrics: wide, chords: song.chords, options: o).compactMap { r -> String? in if case let .lyric(_, w) = r { return w }; return nil }
            check(wideRows.count > 1 && wideRows.allSatisfy { $0.count <= ChordSheet.width }, "long lines wrap at word breaks within the page width (\(wideRows.map(\.count)))")

            // diagrams: each chord once, in order of first use; no-chord skipped; capo gives the shape's root
            let mixed = [span(0, 1, 0, "maj"), span(1, 2, 7, "maj"), span(2, 3, 0, "maj"), span(3, 4, 9, "min"), span(4, 5, nil, nil), span(5, 6, 7, "maj")]
            check(ChordSheet.diagramChords(mixed, options: o).map(\.label) == ["C", "G", "Am"], "diagrams list each chord once, in order of first use")
            var capo = o; capo.capo = 2
            check(ChordSheet.diagramChords(mixed, options: capo).map(\.shapeRoot) == [10, 5, 7], "with a capo the diagrams show the shapes played")

            // pages: never over the space, and a heading never ends a page
            let pages = ChordSheet.paginate([24, 34, 24, 34, 34], budget: 70, headings: [0, 2])
            check(pages == [0..<2, 2..<4, 4..<5], "pages fill up to the space and keep a heading with what follows (got \(pages))")

            // export choices
            check(ChordChart.exportState(content: .report, format: 2) == .init(format: 0, formatEnabled: false, diagramsEnabled: true, scalesEnabled: true),
                  "a full report is always a PDF, with diagrams and scales")
            check(ChordChart.exportState(content: .chart, format: 1) == .init(format: 1, formatEnabled: true, diagramsEnabled: false, scalesEnabled: false),
                  "a plain-text chord chart has no diagrams or scales")
            check(ChordChart.exportState(content: .chart, format: 0).diagramsEnabled, "a PDF chord chart has diagrams")
            check(ChordChart.diagramInstruments.firstIndex(of: "piano") == 3 && ChordChart.diagramInstruments.firstIndex(of: "ukulele") == 2,
                  "the diagram choice lists guitar, bass, ukulele and piano, so the Chords panel's pick opens selected")

            // the PDFs themselves
            MainActor.assumeIsolated {
                var settings = GuitarSettings(); settings.instrument = .bass
                let report = ChordChart.reportPDF(title: "Test Song", analysis: song, chords: song.chords, lyrics: timed, options: o, settings: settings)
                let doc = PDFDocument(data: report)
                check(doc?.pageCount == 4, "the full report has lyrics, diagram and two scale pages (\(doc?.pageCount ?? 0))")
                let first = doc?.page(at: 0)?.string ?? ""
                check(first.contains("Test Song") && first.contains("Page 1 of 4") && first.contains("Key: C major"), "every page has the song's header and page number")
                let last = doc?.page(at: 3)?.string ?? ""
                check(last.contains("Test Song") && last.contains("Page 4 of 4") && last.contains("Bass"), "the scale pages say which instrument they're drawn for")
                let bare = PDFDocument(data: ChordChart.reportPDF(title: "Test Song", analysis: song, chords: song.chords, lyrics: nil, options: o, settings: settings))
                check((bare?.page(at: 0)?.string ?? "").contains("no lyrics yet"), "a report without lyrics says how to add them")
                var piano = o; piano.instrument = "piano"
                let chart = ChordChart.chartPDF(title: "Test Song", analysis: song, chords: song.chords, options: piano, settings: settings)
                let cdoc = PDFDocument(data: chart)
                check(cdoc?.pageCount == 2 && (cdoc?.page(at: 1)?.string ?? "").contains("Piano"), "a PDF chord chart adds a diagram page for the chosen instrument")
            }
        }

        exit(failed == 0 ? 0 : 1)
    }
}
