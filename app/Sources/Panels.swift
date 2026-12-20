import SwiftUI

// MARK: Chords

struct ChordsPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage("chordLevel") private var levelRaw = ChordLevel.basic.rawValue
    @AppStorage("chordInstrument") private var instrument = "guitar"
    @Environment(GuitarModel.self) private var g
    @State private var capo = 0
    @State private var editing: Int? = nil
    @State private var editText = ""

    var level: ChordLevel { ChordLevel(rawValue: levelRaw) ?? .full }

    var body: some View {
        let p = model.player
        if let a = p.analysis {
            let flats = ChordTheory.useFlats(keyRoot: a.key.root, mode: a.key.mode, transpose: p.practice.semitones)
            let chords = effectiveChords(a)
            let idx = p.chordIndex(at: p.currentTime)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("", selection: $levelRaw) { ForEach(ChordLevel.allCases) { Text($0.title).tag($0.rawValue) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 130)
                    Spacer()
                    Stepper("Capo \(capo)", value: $capo, in: 0...9).font(.caption)
                }
                // current + next
                HStack(alignment: .center, spacing: 14) {
                    let cur = idx.map { chords[$0] }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NOW").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                        Text(label(cur, flats)).font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(Theme.accentText)
                            .minimumScaleFactor(0.5).lineLimit(1)
                        if instrument == "bass" {
                            Picker("Bass strings", selection: Bindable(g).settings.bassStrings) { Text("4 strings").tag(4); Text("5 strings").tag(5) }
                                .labelsHidden().fixedSize().help("4-string bass (E A D G) or 5-string bass (B E A D G)")
                        }
                    }
                    .frame(width: 120, alignment: .leading)
                    if let c = cur, let r = c.root, let q = c.quality {
                        ChordDiagram(instrument: instrument, root: ((r + p.practice.semitones - capo) % 12 + 12) % 12,
                                     soundingRoot: ((r + p.practice.semitones) % 12 + 12) % 12,
                                     quality: ChordTheory.simplify(q, level), bassStrings: g.settings.bassStrings)
                    }
                }
                Picker("", selection: $instrument) {
                    Text("Guitar").tag("guitar"); Text("Bass").tag("bass"); Text("Ukulele").tag("ukulele"); Text("Piano").tag("piano")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280)
                HStack(spacing: 6) {
                    Text("NEXT").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                    ForEach(nextChords(chords, from: idx), id: \.offset) { _, c in
                        Text(label(c, flats)).font(.system(size: 15, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
                    }
                }
                Divider().overlay(Theme.border)
                Text("Whole song").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                            ForEach(Array(chords.enumerated()), id: \.offset) { i, c in
                                Text(label(c, flats))
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .frame(maxWidth: .infinity, minHeight: 30)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(i == idx ? Theme.accent.opacity(0.3) : Theme.raised))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(i == idx ? Theme.accent : .clear))
                                    .id(i)
                                    .onTapGesture { p.seek(to: c.start) }
                                    .contextMenu {
                                        Button("Edit chord…") {
                                            editing = i
                                            // edits are stored at the song's original key, so show it untransposed
                                            editText = ChordTheory.label(root: c.root, quality: c.quality, transpose: 0, level: .full, capo: 0, flats: flats)
                                        }
                                        Button("Loop from here to the next chord") { p.setLoop(c.start, c.end) }
                                    }
                            }
                        }
                    }
                    .onChange(of: idx) { _, new in if let new { withAnimation { proxy.scrollTo(new, anchor: .center) } } }
                }
                HStack(alignment: .top) {
                    Text("Detected from the instruments only (\(a.chords.count) changes). Right-click a chord to fix it.")
                        .font(.caption2).foregroundStyle(Theme.muted)
                    Spacer(minLength: 6)
                    Button("Export chart…") {
                        ChordChart.save(title: p.title, analysis: a, chords: chords,
                                        options: .init(transpose: p.practice.semitones, capo: capo, level: level, flats: flats),
                                        settings: g.settings, model: model)
                    }
                    .buttonStyle(PillButtonStyle()).fixedSize()
                    .help("Save the chord chart, or a full report with lyrics, chords, diagrams and scales")
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 12)
            .alert("Edit chord", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("e.g. F#m7", text: $editText)
                Button("Save") { saveEdit() }
                Button("Cancel", role: .cancel) { editing = nil }
            } message: { Text("Type a chord like C, Am, G7, Fmaj7, Dsus4. Shown at the song's original key.") }
        } else {
            PanelPlaceholder(icon: "music.quarternote.3", text: "Chords show up once the song has been analysed.")
        }
    }

    func effectiveChords(_ a: Analysis) -> [ChordSpan] {
        guard let song = model.song(model.openSongID), !song.chordEdits.isEmpty else { return a.chords }
        var out = a.chords
        for (k, v) in song.chordEdits {
            if let i = Int(k), i < out.count, let parsed = ChordTheory.parse(v) {
                out[i].root = parsed.root; out[i].quality = parsed.quality; out[i].label = v
            }
        }
        return out
    }

    func label(_ c: ChordSpan?, _ flats: Bool) -> String {
        guard let c else { return "–" }
        return ChordTheory.label(root: c.root, quality: c.quality, transpose: model.player.practice.semitones, level: level, capo: capo, flats: flats)
    }

    func nextChords(_ chords: [ChordSpan], from idx: Int?) -> [(offset: Int, element: ChordSpan)] {
        let start = (idx ?? -1) + 1
        return Array(chords.enumerated().dropFirst(max(0, start)).filter { $0.element.root != nil }.prefix(4))
            .map { (offset: $0.offset, element: $0.element) }
    }

    func saveEdit() {
        guard let i = editing, let id = model.openSongID else { return }
        if ChordTheory.parse(editText) != nil {
            model.update(id) { $0.chordEdits[String(i)] = editText }
        } else {
            model.showToast("That chord name wasn't recognised.")
        }
        editing = nil
    }
}

/// Scales that suit the open song's key, on a fretboard across the bottom of the player.
struct ScaleStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(GuitarModel.self) private var g
    @State private var index = 0

    var body: some View {
        let p = model.player
        Group {
            if let a = p.analysis {
                let shift = ((p.practice.semitones % 12) + 12) % 12 // follows Key Up / Key Down
                let root = (a.key.root + shift) % 12
                let notes = Set(GuitarModel.songNotes(a.chords).map { ($0 + shift) % 12 })
                let list = Guitar.suggestedScales(root: root, minor: a.key.mode != "major", songNotes: notes)
                let i = index % list.count
                let pick = list[i]
                let pcs = pick.scale.degrees.map { (pick.root + Guitar.semitones($0)) % 12 }
                let names = Guitar.spell(root: pick.root, degrees: pick.scale.degrees)
                let t = g.tuning
                let title = "\(names[0]) \(pick.scale.name)"
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Button { index = (i + list.count - 1) % list.count } label: { Image(systemName: "chevron.left") }
                            .help("Previous scale").accessibilityLabel("Previous scale")
                        Text(title).font(.headline)
                        Button { index = (i + 1) % list.count } label: { Image(systemName: "chevron.right") }
                            .help("Next scale").accessibilityLabel("Next scale")
                        Text("\(i + 1) of \(list.count) for \(Guitar.spell(root: root, degrees: ["1"])[0]) \(a.key.mode == "major" ? "major" : "minor")")
                            .font(.caption).foregroundStyle(Theme.muted)
                        Spacer()
                        InstrumentPicker()
                        Button { model.scalesOpen = false } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(Theme.muted)
                            .help("Close the scales").accessibilityLabel("Close the scales")
                    }
                    HStack(spacing: 8) {
                        Text(names.joined(separator: " · ")).font(.caption.weight(.semibold))
                        Text(pick.why).font(.caption).foregroundStyle(Theme.muted)
                        Spacer()
                        if !notes.isEmpty {
                            let out = pick.outside.compactMap { pc in pcs.firstIndex(of: pc).map { names[$0] } }
                            Text(out.isEmpty ? "Every note is in the song's chords" : "Not in the song's chords: \(out.joined(separator: ", "))")
                                .font(.caption).foregroundStyle(out.isEmpty ? Theme.success : Theme.muted)
                        }
                    }
                    FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded,
                                  dots: dots(Guitar.wholeNeck(root: pick.root, degrees: pick.scale.degrees, tuning: t, frets: g.settings.frets),
                                             root: pick.root, degrees: pick.scale.degrees, tuning: t, labels: g.settings.labels),
                                  summary: "\(title) on the fretboard", onTap: { s, f in g.sound.pluck(g.pitch(s, f)) })
                        .frame(height: 150)
                }
            } else {
                HStack {
                    Text("Scales appear once the song's key is found.").font(.callout).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { model.scalesOpen = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(Theme.muted).accessibilityLabel("Close the scales")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.surface)
        .onChange(of: model.openSongID) { index = 0 }
    }
}

/// One chord's diagram for the chosen instrument: `root` is the shape played (after any capo),
/// `soundingRoot` the chord as it sounds, which is what a piano shows.
struct ChordDiagram: View {
    let instrument: String
    let root: Int
    let soundingRoot: Int
    let quality: String
    let bassStrings: Int

    var body: some View {
        switch instrument {
        case "bass":
            GuitarDiagram(shape: ChordTheory.bassShape(root: root, quality: quality, strings: bassStrings))
                .frame(width: bassStrings == 5 ? 76 : 62, height: 104)
        case "ukulele":
            GuitarDiagram(shape: ChordTheory.ukuleleShape(root: root, quality: quality)).frame(width: 70, height: 104)
        case "piano":
            PianoDiagram(notes: ChordTheory.notes(root: soundingRoot, quality: quality)).frame(width: 150, height: 60)
        default:
            GuitarDiagram(shape: ChordTheory.guitarShape(root: root, quality: quality)).frame(width: 90, height: 104)
        }
    }
}

struct GuitarDiagram: View {
    let shape: ChordTheory.GuitarShape
    var fingers: [Int]? = nil // finger numbers drawn in the dots, strings in the same order as the frets
    var body: some View {
        Canvas { ctx, size in
            let strings = shape.frets.count, frets = 4
            let left: CGFloat = 12, top: CGFloat = 16
            let w = size.width - left * 2, h = size.height - top - 8
            let sx = w / CGFloat(strings - 1), fy = h / CGFloat(frets)
            let base = shape.baseFret
            for s in 0..<strings {
                var p = Path(); p.move(to: CGPoint(x: left + CGFloat(s) * sx, y: top)); p.addLine(to: CGPoint(x: left + CGFloat(s) * sx, y: top + h))
                ctx.stroke(p, with: .color(Theme.muted), lineWidth: 1)
            }
            for f in 0...frets {
                var p = Path(); p.move(to: CGPoint(x: left, y: top + CGFloat(f) * fy)); p.addLine(to: CGPoint(x: left + w, y: top + CGFloat(f) * fy))
                ctx.stroke(p, with: .color(Theme.muted), lineWidth: f == 0 && base == 1 ? 3 : 1)
            }
            if base > 1 {
                ctx.draw(Text("\(base)fr").font(.system(size: 9)).foregroundColor(Theme.muted), at: CGPoint(x: left + w + 2, y: top + fy / 2), anchor: .leading)
            }
            for (s, fret) in shape.frets.enumerated() {
                let x = left + CGFloat(s) * sx
                if fret < 0 {
                    ctx.draw(Text("×").font(.system(size: 10)).foregroundColor(Theme.muted), at: CGPoint(x: x, y: top - 8))
                } else if fret == 0 {
                    ctx.stroke(Path(ellipseIn: CGRect(x: x - 3.5, y: top - 12, width: 7, height: 7)), with: .color(Theme.text), lineWidth: 1)
                } else {
                    let rel = base > 1 ? fret - base + 1 : fret
                    let y = top + (CGFloat(rel) - 0.5) * fy
                    let r: CGFloat = fingers == nil ? 5 : 6.5
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(Theme.accent))
                    if let f = fingers?[s], f > 0 {
                        ctx.draw(Text("\(f)").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.onAccent), at: CGPoint(x: x, y: y))
                    }
                }
            }
        }
    }
}

struct PianoDiagram: View {
    let notes: [Int]
    var body: some View {
        Canvas { ctx, size in
            let whites = [0, 2, 4, 5, 7, 9, 11]
            let blacks: [Int: CGFloat] = [1: 1, 3: 2, 6: 4, 8: 5, 10: 6]
            let ww = size.width / 14
            let set = Set(notes)
            for o in 0..<2 {
                for (i, n) in whites.enumerated() {
                    let r = CGRect(x: CGFloat(o * 7 + i) * ww, y: 0, width: ww - 1, height: size.height)
                    let key = Path(roundedRect: r, cornerRadius: 2) // real key colours in both modes
                    ctx.fill(key, with: .color(set.contains(n) ? Theme.accent : .white))
                    ctx.stroke(key, with: .color(Theme.borderInput), lineWidth: 0.5)
                }
            }
            for o in 0..<2 {
                for (n, pos) in blacks {
                    let r = CGRect(x: (CGFloat(o * 7) + pos) * ww - ww * 0.3, y: 0, width: ww * 0.6, height: size.height * 0.6)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(set.contains(n) ? Theme.accent : .black))
                }
            }
        }
    }
}

// MARK: Lyrics

struct LyricsPanel: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        let p = model.player
        let song = model.song(model.openSongID)
        if let lyr = p.lyrics, !lyr.lines.isEmpty {
            let t = p.currentTime
            let cur = lyr.lines.lastIndex { $0.start <= t + 0.05 }
            VStack(spacing: 8) {
                countdown(lyr, t)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(lyr.lines.enumerated()), id: \.offset) { i, line in
                                lineView(line, active: i == cur, past: (cur ?? -1) > i, t: t)
                                    .id(i)
                                    .onTapGesture { p.seek(to: line.start) }
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 40)
                    }
                    .onChange(of: cur) { _, new in if let new { withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(new, anchor: .center) } } }
                }
                HStack {
                    Text(lyr.edited == true ? "Edited" : "Transcribed on this Mac\(lyr.language.map { " · \($0.uppercased())" } ?? "")")
                        .font(.caption2).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Edit") { draft = lyr.lines.map(\.text).joined(separator: "\n"); editing = true }.buttonStyle(PillButtonStyle())
                }.padding(.horizontal, 14).padding(.bottom, 10)
            }
            .sheet(isPresented: $editing) { LyricsEditor(draft: $draft) { save($0, lyr) } }
        } else if song?.lyricsStatus == "running" {
            VStack(spacing: 10) {
                Spacer(); ProgressView(); Text("Writing down the lyrics…").foregroundStyle(Theme.muted)
                Text("Listening to the vocal part only. First run downloads the speech model (≈1.5 GB).").font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Spacer()
            }.padding()
        } else {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "text.quote").font(.system(size: 30)).foregroundStyle(Theme.muted)
                Text("No lyrics yet").font(.headline)
                Text("Transcribe them from the isolated vocals, or paste your own.").font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                if song?.lyricsStatus == "failed" { Text("Last try failed.").font(.caption).foregroundStyle(Theme.danger) }
                Button("Transcribe lyrics") { if let id = model.openSongID { model.transcribeLyrics(id) } }
                    .buttonStyle(AccentButtonStyle()).disabled(!EngineClient.isConfigured)
                Button("Paste lyrics…") { draft = ""; editing = true }.buttonStyle(PillButtonStyle())
                Spacer()
            }
            .padding()
            .sheet(isPresented: $editing) { LyricsEditor(draft: $draft) { save($0, nil) } }
        }
    }

    @ViewBuilder func countdown(_ lyr: Lyrics, _ t: Double) -> some View {
        // Karaoke countdown: when the next line starts within 3 s after a gap of 4 s or more
        if let next = lyr.lines.first(where: { $0.start > t }) {
            let prevEnd = lyr.lines.last(where: { $0.end <= t })?.end ?? 0
            let wait = next.start - t
            if wait <= 3, next.start - prevEnd >= 4 {
                HStack(spacing: 8) {
                    ForEach(0..<3) { i in
                        Circle().fill(Double(i) < wait.rounded(.up) ? Theme.accent : Theme.raised).frame(width: 12, height: 12)
                    }
                }.padding(.top, 6)
            }
        }
    }

    func lineView(_ line: LyricLine, active: Bool, past: Bool, t: Double) -> some View {
        Group {
            if active, !line.words.isEmpty {
                line.words.reduce(Text("")) { acc, w in
                    acc + Text(w.text + " ").foregroundColor(w.start <= t ? Theme.accentText : Theme.text)
                }
            } else {
                Text(line.text).foregroundColor(past ? Theme.muted : (active ? Theme.accentText : Theme.text.opacity(0.8)))
            }
        }
        .font(.system(size: active ? 20 : 16, weight: active ? .bold : .medium))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Keeps each line's timing when the line count matches; otherwise spreads lines over the song.
    func save(_ text: String, _ old: Lyrics?) {
        guard let id = model.openSongID else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }
        var out: [LyricLine] = []
        if let old, old.lines.count == lines.count {
            out = zip(old.lines, lines).map { o, s in LyricLine(start: o.start, end: o.end, text: s, words: s == o.text ? o.words : []) }
        } else {
            let dur = model.player.duration
            let step = dur / Double(max(1, lines.count))
            out = lines.enumerated().map { i, s in LyricLine(start: Double(i) * step, end: Double(i + 1) * step, text: s, words: []) }
        }
        let lyr = Lyrics(language: old?.language, edited: true, lines: out)
        LibraryStore.saveLyrics(lyr, id)
        model.player.lyrics = lyr
        model.update(id) { $0.lyricsStatus = "done" }
    }
}

struct LyricsEditor: View {
    @Binding var draft: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit lyrics").font(.title3.weight(.semibold))
            Text("One line per row. If you keep the same number of lines, the timing is kept.").font(.caption).foregroundStyle(Theme.muted)
            TextEditor(text: $draft).font(.system(size: 14)).frame(minHeight: 320).scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Save") { onSave(draft); dismiss() }.buttonStyle(AccentButtonStyle()) }
        }
        .padding(20).frame(width: 480)
    }
}

// MARK: Practice

struct PracticePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.player
        @Bindable var player = p
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                group("Loop") {
                    Toggle("Loop on", isOn: $player.practice.loopOn).disabled(p.practice.loop == nil)
                    if let l = p.practice.loop {
                        Text("\(Theme.timePrecise(l.start)) → \(Theme.timePrecise(l.end))  ·  \(String(format: "%.1f", l.end - l.start)) s")
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                        Button("Clear loop") { p.clearLoop() }.buttonStyle(PillButtonStyle())
                    } else {
                        Text("Drag across the waveform, press [ and ], or pick a section.").font(.caption).foregroundStyle(Theme.muted)
                    }
                    Picker("Between repeats", selection: $player.practice.loopGapBeats) {
                        Text("Straight back in").tag(0)
                        Text("1 bar count-in").tag(max(1, p.analysis?.beatsPerBar ?? 4))
                        Text("2 bars count-in").tag(2 * max(1, p.analysis?.beatsPerBar ?? 4))
                    }
                }
                MarkersGroup()
                if let secs = p.analysis?.sections, secs.count > 1 {
                    group("Sections") {
                        FlowRow(items: secs) { s in
                            Button(s.label) { p.loopSection(s) }.buttonStyle(PillButtonStyle(on: p.practice.loop == LoopRegion(start: s.start, end: s.end) && p.practice.loopOn))
                        }
                    }
                }
                group("Speed trainer") {
                    Toggle("Get faster each time the loop repeats", isOn: $player.practice.trainerOn)
                    HStack {
                        Text("Step"); Spacer()
                        Picker("", selection: $player.practice.trainerStep) {
                            Text("+2%").tag(0.02); Text("+5%").tag(0.05); Text("+10%").tag(0.10)
                        }.labelsHidden().frame(width: 90)
                    }
                    HStack {
                        Text("Stop at"); Spacer()
                        Picker("", selection: $player.practice.trainerTarget) {
                            ForEach([0.8, 0.9, 1.0, 1.1, 1.2], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
                        }.labelsHidden().frame(width: 90)
                    }
                    Text("Start slow (e.g. 70%), turn on the loop, and the speed climbs by itself.").font(.caption).foregroundStyle(Theme.muted)
                }
                group("Click") {
                    Toggle("Click follows the song's beat", isOn: $player.practice.clickOn).disabled(p.analysis == nil)
                    HStack { Text("Volume"); Slider(value: $player.practice.clickVolume, in: 0...1.5) }
                    HStack {
                        Text("Nudge"); Spacer()
                        Button("−10 ms") { p.practice.clickOffsetMs -= 10 }.buttonStyle(PillButtonStyle())
                        Text("\(Int(p.practice.clickOffsetMs)) ms").monospacedDigit().frame(width: 56)
                        Button("+10 ms") { p.practice.clickOffsetMs += 10 }.buttonStyle(PillButtonStyle())
                    }
                    Text("Beat one is accented. If the click feels early or late, nudge it.").font(.caption).foregroundStyle(Theme.muted)
                }
                group("Fine tuning") {
                    HStack {
                        Text("Cents"); Slider(value: Binding(get: { Double(p.practice.cents) }, set: { p.practice.cents = Int($0) }), in: -50...50, step: 1)
                        Text("\(p.practice.cents)").monospacedDigit().frame(width: 30)
                    }
                    Text("For tuning to a record that isn't at A440.").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .padding(14)
        }
    }

    func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
            content()
        }
    }
}

struct FlowRow<Item: Hashable, V: View>: View {
    let items: [Item]
    let content: (Item) -> V
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

struct PanelPlaceholder: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(Theme.muted)
            Text(text).font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Spacer()
        }.padding()
    }
}

/// Markers: drop one at the playhead, jump, rename, delete.
struct MarkersGroup: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: Marker? = nil
    @State private var nameText = ""

    var body: some View {
        let p = model.player
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Markers").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { model.addMarker() } label: { Label("Add at \(Theme.time(p.currentTime))", systemImage: "flag") }
                    .buttonStyle(PillButtonStyle()).fixedSize()
                    .help("Drop a marker at the playhead (M)")
            }
            if model.openMarkers.isEmpty {
                Text("Mark the spots you keep coming back to. Press M while playing.").font(.caption).foregroundStyle(Theme.muted)
            }
            ForEach(model.openMarkers) { m in
                HStack(spacing: 8) {
                    Button(Theme.time(m.time)) { p.seek(to: m.time) }
                        .buttonStyle(.plain).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accentText)
                    Text(m.label).font(.system(size: 13)).lineLimit(1)
                    Spacer()
                    Button { nameText = m.label; renaming = m } label: { Image(systemName: "pencil") }
                        .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Rename")
                    Button { model.deleteMarker(m.id) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Delete")
                }
                .contextMenu {
                    Button("Loop from here to the next marker") {
                        let next = model.openMarkers.first { $0.time > m.time + 0.1 }?.time ?? p.duration
                        p.setLoop(m.time, next, enable: true)
                    }
                }
            }
        }
        .alert("Rename marker", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Rename") { if let m = renaming { model.renameMarker(m.id, to: nameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}
