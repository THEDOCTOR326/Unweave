import SwiftUI

struct ProgressionsScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var prog = Guitar.library[0]
    @State private var beatsPerChord = 4
    @State private var clickOn = true
    @State private var palette = "Major triads"
    @State private var customRoot = 0
    @State private var customSymbol = "7"
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        @Bindable var g = g
        let t = g.tuning
        let chords = prog.numerals.map { Guitar.chord(numeral: $0, key: g.keyRoot) }
        HStack(spacing: 0) {
            library
            Divider()
            GuitarPage(title: prog.name, subtitle: prog.genre) {
                HStack(spacing: 12) {
                    KeyPicker(root: $g.keyRoot)
                    Stepper("\(Int(g.settings.bpm)) BPM", value: $g.settings.bpm, in: 40...240, step: 2).frame(width: 140)
                        .onChange(of: g.settings.bpm) { g.sound.setBPM(g.settings.bpm) }
                    Picker("Each chord", selection: $beatsPerChord) { Text("2 beats").tag(2); Text("4 beats").tag(4); Text("8 beats").tag(8) }.frame(width: 170)
                    Toggle("Click", isOn: $clickOn)
                    Spacer()
                    Button { g.sound.playing ? g.sound.stop() : play(chords) } label: {
                        Label(g.sound.playing ? "Stop" : "Play", systemImage: g.sound.playing ? "stop.fill" : "play.fill")
                    }
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(prog.numerals.isEmpty)
                }
                TimelineView(.periodic(from: .now, by: 0.05)) { _ in
                    let current = g.sound.playing && !prog.numerals.isEmpty ? Int(g.sound.position / Double(beatsPerChord)) % prog.numerals.count : -1
                    VStack(alignment: .leading, spacing: 14) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 10) {
                                ForEach(Array(prog.numerals.enumerated()), id: \.offset) { i, n in
                                    chordCard(i, n, chords[i], current: i == current)
                                }
                            }
                        }
                        let focus = current >= 0 ? current : 0
                        if chords.indices.contains(focus), let c = chords[focus], let v = Guitar.voicings(root: c.root, type: c.type, tuning: t, limit: 1).first {
                            let cells = v.frets.enumerated().filter { $0.element >= 0 }.map { s, f -> Guitar.FretNote in
                                let pc = (t.notes[s] + f) % 12
                                return Guitar.FretNote(string: s, fret: f, degree: c.type.degrees.first { (c.root + Guitar.semitones($0)) % 12 == pc } ?? "1")
                            }
                            FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded,
                                          dots: dots(cells, root: c.root, degrees: c.type.degrees, tuning: t, labels: g.settings.labels),
                                          summary: "\(c.name) shape on the fretboard") { s, f in g.sound.pluck(g.pitch(s, f)) }
                                .frame(height: 200)
                        }
                    }
                }
                builder
            }
        }
        .onAppear { takeOpened() }
        .onChange(of: g.openProgression) { takeOpened() }
        .onDisappear { g.sound.stop() }
        .alert("Save progression", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") { save() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var library: some View {
        List {
            if !g.progress.progressions.isEmpty {
                Section("Saved") {
                    ForEach(g.progress.progressions) { p in
                        row(p).contextMenu { Button("Delete", role: .destructive) { g.progress.progressions.removeAll { $0.id == p.id } } }
                    }
                }
            }
            ForEach(Array(Dictionary(grouping: Guitar.library, by: \.genre).keys.sorted()), id: \.self) { genre in
                Section(genre) { ForEach(Guitar.library.filter { $0.genre == genre }) { row($0) } }
            }
        }
        .frame(width: 250)
    }

    private func row(_ p: Guitar.Progression) -> some View {
        Button { g.sound.stop(); prog = p } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(.system(size: 13, weight: prog.id == p.id ? .bold : .regular))
                Text(p.numerals.joined(separator: " – ")).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(prog.id == p.id ? Theme.accentText : Theme.text)
    }

    private func chordCard(_ i: Int, _ numeral: String, _ c: (root: Int, type: Guitar.ChordType, name: String)?, current: Bool) -> some View {
        let t = g.tuning
        let v = c.flatMap { Guitar.voicings(root: $0.root, type: $0.type, tuning: t, limit: 1).first }
        return VStack(spacing: 4) {
            Text(numeral).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            if let v { ChordBox(voicing: v, leftHanded: g.settings.leftHanded, name: c?.name) } else { Text(c?.name ?? "?").font(.headline).frame(height: 110) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(current ? Theme.accent.opacity(0.25) : Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(current ? Theme.accent : Theme.border))
        .onTapGesture { if let v { g.strum(v.pitches(t)) } }
        .contextMenu {
            Button("Move Left") { move(i, -1) }.disabled(i == 0)
            Button("Move Right") { move(i, 1) }.disabled(i == prog.numerals.count - 1)
            Button("Remove", role: .destructive) { g.sound.stop(); prog.numerals.remove(at: i) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Click to hear it. Right-click to move or remove it.")
    }

    private var builder: some View {
        @Bindable var g = g
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Build").font(.headline)
                Spacer()
                Button("New") { g.sound.stop(); prog = Guitar.Progression(name: "My progression", genre: "Custom", numerals: []) }
                Button("Save…") { newName = prog.genre == "Custom" || g.progress.progressions.contains { $0.id == prog.id } ? prog.name : prog.name + " (mine)"; naming = true }
                    .disabled(prog.numerals.isEmpty)
            }
            Picker("Add from", selection: $palette) {
                ForEach(Array(Guitar.diatonic.keys.sorted()), id: \.self) { Text($0).tag($0) }
                Text("Any chord").tag("Any chord")
            }
            .pickerStyle(.segmented).labelsHidden()
            if palette == "Any chord" {
                HStack {
                    KeyPicker(root: $customRoot)
                    Picker("Type", selection: $customSymbol) { ForEach(Guitar.chordTypes) { Text(Guitar.rootNames[customRoot] + $0.symbol).tag($0.symbol) } }.frame(width: 160)
                    Button("Add") { if let ty = Guitar.chordType(customSymbol) { add(Guitar.numeral(root: customRoot, type: ty, key: g.keyRoot)) } }
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(Guitar.diatonic[palette] ?? [], id: \.self) { n in
                        Button { add(n) } label: {
                            VStack(spacing: 1) {
                                Text(n).font(.system(size: 12, weight: .semibold))
                                Text(Guitar.chordName(numeral: n, key: g.keyRoot) ?? "").font(.caption).foregroundStyle(Theme.muted)
                            }
                            .frame(minWidth: 54)
                        }
                    }
                }
            }
            Text("Click a chord above to hear it; right-click it to move or remove it.").font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
    }

    private func add(_ numeral: String) {
        g.sound.stop()
        if prog.genre != "Custom" && !g.progress.progressions.contains(where: { $0.id == prog.id }) {
            prog = Guitar.Progression(name: prog.name + " (mine)", genre: "Custom", numerals: prog.numerals)
        }
        prog.numerals.append(numeral)
    }

    private func move(_ i: Int, _ by: Int) {
        g.sound.stop()
        prog.numerals.swapAt(i, i + by)
    }

    private func save() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        prog.name = name
        if prog.genre != "Custom" && prog.genre != "From a song" { prog.id = UUID() }
        prog.genre = "Custom"
        if let i = g.progress.progressions.firstIndex(where: { $0.id == prog.id }) { g.progress.progressions[i] = prog } else { g.progress.progressions.append(prog) }
    }

    private func takeOpened() {
        if let p = g.openProgression { g.sound.stop(); prog = p; g.openProgression = nil }
    }

    private func play(_ chords: [(root: Int, type: Guitar.ChordType, name: String)?]) {
        let t = g.tuning
        let chordShapes = chords.map { c in c.flatMap { Guitar.voicings(root: $0.root, type: $0.type, tuning: t, limit: 1).first?.pitches(t) } ?? [] }
        let shapes = g.isBass ? chordShapes.map { $0.min().map { [$0] } ?? [] } : chordShapes // bass plays each chord's root
        let bar = GuitarSound.Meter(name: "", beats: beatsPerChord, groups: beatsPerChord == 8 ? [4, 4] : [beatsPerChord])
        let clicks: [GuitarSound.Hit] = clickOn ? (0..<shapes.count).flatMap { i in GuitarSound.clicks(meter: bar, subdivision: 1, accents: true).map { h -> GuitarSound.Hit in var h = h; h.beat += Double(i * beatsPerChord); return h } } : []
        g.sound.play(notes: GuitarSound.strums(chords: shapes, beatsPerChord: beatsPerChord), clicks: clicks,
                     beats: Double(shapes.count * beatsPerChord), bpm: g.settings.bpm, loop: true)
        g.practised()
    }
}
