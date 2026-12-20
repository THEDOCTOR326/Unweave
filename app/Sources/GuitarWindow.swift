import SwiftUI

/// The Guitar window: Guitar in a window of its own, beside the main one.
struct GuitarWindow: View {
    @Environment(GuitarModel.self) private var g
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var section: GuitarSection? = nil // this window's own screen, so it can differ from the main window's

    var body: some View {
        let shown = section ?? g.section
        NavigationSplitView {
            List(selection: Binding(get: { shown }, set: { section = $0 })) {
                ForEach(GuitarSection.groups(for: g.settings.instrument), id: \.0) { group in
                    Section(group.0) {
                        ForEach(group.1) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
            .safeAreaInset(edge: .bottom) { StreakLabel().padding(12).frame(maxWidth: .infinity, alignment: .leading) }
        } detail: {
            GuitarDetail(section: shown) { section = $0 }
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            g.section = shown
                            app.sidebar = .guitar(shown) // an open song stays loaded
                            openWindow(id: "main"); dismissWindow(id: "guitar")
                        } label: { Label("Back to Main Window", systemImage: "macwindow") }
                        .labelStyle(.titleAndIcon)
                        .help("Show Guitar in the main Unweave window and close this one")
                    }
                }
        }
        .onAppear { if section == nil { section = g.section } } // starts on the main window's screen, then goes its own way
        .onChange(of: g.settings.instrument) { if g.isBass && shown == .caged { section = .scales } }
    }
}

private struct GuitarGoKey: EnvironmentKey {
    static let defaultValue: (GuitarSection) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Opens another guitar screen in the window this view is in.
    var guitarGo: (GuitarSection) -> Void {
        get { self[GuitarGoKey.self] }
        set { self[GuitarGoKey.self] = newValue }
    }
}

/// The guitar screens and their toolbar: the main window's Guitar section and the Guitar window both show this.
struct GuitarDetail: View {
    @Environment(GuitarModel.self) private var g
    @Environment(AppModel.self) private var app
    let section: GuitarSection
    let go: (GuitarSection) -> Void

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            Group {
                switch section {
                case .scales: ScalesScreen()
                case .chords: ChordsScreen()
                case .caged: CagedScreen()
                case .progressions: ProgressionsScreen()
                case .identify: IdentifyScreen()
                case .today: TodayScreen()
                case .drills: DrillsScreen()
                case .exercises: ExercisesScreen()
                case .progress: ProgressScreen()
                case .metronome: MetronomeScreen()
                case .maps: MapsScreen()
                case .settings: GuitarSettingsScreen()
                }
            }
            .id("\(section.rawValue)|\(g.tuning.id)") // fresh screen state when the instrument or tuning changes
        }
        .toolbar {
            ToolbarItem(placement: .principal) { InstrumentPicker() }
            ToolbarItemGroup {
                if let song = app.song(app.openSongID), let analysis = app.player.analysis {
                    Button { app.player.togglePlay() } label: {
                        Label(app.player.isPlaying ? "Pause the song" : "Play the song",
                              systemImage: app.player.isPlaying ? "pause.fill" : "play.fill")
                    }
                    .help(app.player.isPlaying ? "Pause \(song.title)" : "Play \(song.title) to play along")
                    Button { g.load(song: song.title, analysis: analysis); go(.progressions) } label: {
                        Label("Use \(song.title)", systemImage: "music.note")
                    }
                    .help("Set the key to \(analysis.key.display) and open the song's chords as a progression")
                }
                SavedMenu()
                if g.sound.playing {
                    Button { g.sound.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                }
            }
        }
        .onDisappear { g.sound.stop() }
        .environment(\.guitarGo, go) // the screens and the toolbar's menus move within this window
    }
}

/// Days in a row with some practice.
struct StreakLabel: View {
    @Environment(GuitarModel.self) private var g
    var body: some View {
        Label(g.streak == 1 ? "1 day in a row" : "\(g.streak) days in a row", systemImage: "flame")
            .font(.caption).foregroundStyle(g.streak > 0 ? Theme.accentText : Theme.muted)
    }
}

/// Guitar or bass, and for bass 4 or 5 strings. Shared by every guitar screen and the player's scales strip.
struct InstrumentPicker: View {
    @Environment(GuitarModel.self) private var g

    var body: some View {
        @Bindable var g = g
        HStack(spacing: 8) {
            Picker("Instrument", selection: $g.settings.instrument) { ForEach(Instrument.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Switch between guitar and bass")
            if g.isBass {
                Picker("Bass strings", selection: $g.settings.bassStrings) { Text("4 strings").tag(4); Text("5 strings").tag(5) }
                    .labelsHidden().fixedSize()
                    .help("4-string bass (E A D G) or 5-string bass (B E A D G)")
            }
        }
    }
}

/// Favourites and recently opened items, any of which jumps back to where it was.
struct SavedMenu: View {
    @Environment(GuitarModel.self) private var g
    @Environment(\.guitarGo) private var go

    var body: some View {
        Menu {
            Section("Favourites") {
                if g.progress.favourites.isEmpty { Text("Nothing saved yet") }
                ForEach(g.progress.favourites, id: \.self) { item in Button(Self.title(item)) { open(item) } }
            }
            Section("Recent") {
                ForEach(g.progress.recents.prefix(12), id: \.self) { item in Button(Self.title(item)) { open(item) } }
            }
        } label: { Label("Saved", systemImage: "heart") }
    }

    static func item(scale root: Int, _ name: String) -> String { "scale|\(root)|\(name)" }
    static func item(chord root: Int, _ symbol: String) -> String { "chord|\(root)|\(symbol)" }

    static func title(_ item: String) -> String {
        let p = item.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 3, let r = Int(p[1]), (0..<12).contains(r) else { return item }
        if p[0] == "scale" { return "\(Guitar.rootNames[r]) \(p[2])" }
        if let t = Guitar.chordType(p[2]) { return Guitar.chordName(root: r, type: t) }
        return item
    }

    private func open(_ item: String) {
        let p = item.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 3, let r = Int(p[1]) else { return }
        if p[0] == "scale" { g.keyRoot = r; g.scaleName = p[2]; go(.scales) } else { g.chordRequest = (r, p[2]); go(.chords) }
    }
}

struct FavouriteButton: View {
    @Environment(GuitarModel.self) private var g
    let item: String
    var body: some View {
        let on = g.progress.favourites.contains(item)
        Button { g.toggleFavourite(item) } label: { Image(systemName: on ? "heart.fill" : "heart") }
            .buttonStyle(.borderless).foregroundStyle(on ? Theme.accent : Theme.muted)
            .help(on ? "Remove from favourites" : "Add to favourites")
            .accessibilityLabel(on ? "Remove from favourites" : "Add to favourites")
    }
}

/// Screen frame shared by the Guitar window's screens.
struct GuitarPage<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 22, weight: .bold))
                    if let subtitle { Text(subtitle).foregroundStyle(Theme.muted) }
                }
                content
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Scales

struct ScalesScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var positions = false
    @State private var style = Guitar.PositionStyle.box
    @State private var index = 0
    @State private var triad: Guitar.Triad?

    var body: some View {
        @Bindable var g = g
        let scale = Guitar.scale(g.scaleName)
        let t = g.tuning
        let names = Guitar.spell(root: g.keyRoot, degrees: scale.degrees)
        let neck = Guitar.wholeNeck(root: g.keyRoot, degrees: scale.degrees, tuning: t, frets: g.settings.frets)
        let count = Guitar.positionCount(scale, style: style)
        let pos = positions ? Set(Guitar.position(root: g.keyRoot, scale: scale, tuning: t, index: min(index, count - 1), style: style)) : []
        let posCells = Set(pos.map { "\($0.string):\($0.fret)" })
        let shown: [FretDot] = {
            if let tr = triad {
                let tones = Guitar.wholeNeck(root: tr.root, degrees: tr.degrees, tuning: t, frets: g.settings.frets)
                return dots(tones, root: tr.root, degrees: tr.degrees, tuning: t, labels: g.settings.labels)
            }
            let all = positions ? neck + pos.filter { !neck.contains($0) } : neck
            let dim = positions ? Set(all.filter { !posCells.contains("\($0.string):\($0.fret)") }) : []
            return dots(all, root: g.keyRoot, degrees: scale.degrees, tuning: t, labels: g.settings.labels, dimmed: dim)
        }()
        GuitarPage(title: "\(names[0]) \(scale.name)", subtitle: names.joined(separator: "  ·  ")) {
            HStack(spacing: 12) {
                KeyPicker(root: $g.keyRoot)
                Picker("Scale", selection: $g.scaleName) { ForEach(Guitar.scales) { Text($0.name).tag($0.name) } }.frame(width: 260)
                Picker("Labels", selection: $g.settings.labels) { ForEach(LabelMode.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 190)
                FavouriteButton(item: SavedMenu.item(scale: g.keyRoot, g.scaleName))
                Spacer()
                Button { play(scale, positions ? Array(pos) : nil) } label: { Label("Play", systemImage: "play.fill") }
            }
            HStack(spacing: 12) {
                Picker("Show", selection: $positions) { Text("Whole neck").tag(false); Text("Positions").tag(true) }
                    .pickerStyle(.segmented).frame(width: 220).labelsHidden()
                if positions {
                    Picker("Style", selection: $style) { ForEach(Guitar.PositionStyle.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).frame(width: 220).labelsHidden()
                    Picker("Position", selection: $index) { ForEach(0..<count, id: \.self) { Text("Position \($0 + 1)").tag($0) } }.frame(width: 160)
                }
            }
            FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded, dots: shown,
                          summary: "\(names[0]) \(scale.name) on the fretboard\(positions ? ", position \(index + 1)" : "")") { s, f in
                g.sound.pluck(g.pitch(s, f))
            }
            .frame(height: 230)
            HStack {
                RoleLegend()
                Spacer()
                Text("Formula: " + scale.degrees.map(Guitar.intervalName).joined(separator: " ")).font(.callout).foregroundStyle(Theme.muted)
            }
            let triads = Guitar.diatonicTriads(root: g.keyRoot, scale: scale)
            if !triads.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Chords in this scale").font(.headline)
                    HStack(spacing: 8) {
                        ForEach(triads, id: \.self) { tr in
                            let name = Guitar.spell(root: tr.root, degrees: tr.degrees)[0] + tr.symbol
                            Button {
                                triad = triad == tr ? nil : tr
                                if triad != nil, let v = Guitar.chordType(tr.symbol).flatMap({ Guitar.voicings(root: tr.root, type: $0, tuning: t, limit: 1).first }) {
                                    g.strum(v.pitches(t))
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text(tr.numeral).font(.system(size: 12, weight: .semibold))
                                    Text(name).font(.system(size: 15, weight: .bold))
                                }
                                .frame(width: 62, height: 46)
                                .background(RoundedRectangle(cornerRadius: 8).fill(triad == tr ? Theme.accent.opacity(0.25) : Theme.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(triad == tr ? Theme.accent : Theme.border))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(triad == nil ? "Pick a chord to see its notes across the neck." : "Showing the chord's root, 3rd and 5th. Pick it again to go back to the scale.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .onChange(of: style) { index = 0 }
        .onChange(of: g.scaleName) { index = 0; triad = nil }
        .onChange(of: g.keyRoot) { triad = nil }
        .onAppear { g.remember(SavedMenu.item(scale: g.keyRoot, g.scaleName)) }
    }

    /// Plays the position low to high and back, or one octave from the lowest root when showing the whole neck.
    private func play(_ scale: Guitar.Scale, _ position: [Guitar.FretNote]?) {
        let t = g.tuning
        var pitches: [Int]
        if let position {
            pitches = Array(Set(position.map { t.notes[$0.string] + $0.fret })).sorted()
        } else {
            let low = t.notes[0] + ((g.keyRoot - t.notes[0]) % 12 + 12) % 12
            pitches = scale.degrees.map { low + Guitar.semitones($0) } + [low + 12]
        }
        pitches += pitches.reversed().dropFirst()
        let hits = pitches.enumerated().map { GuitarSound.Hit(beat: Double($0.offset) * 0.5, key: $0.element, velocity: 95, duration: 0.5) }
        g.sound.play(notes: hits, clicks: [], beats: Double(pitches.count) * 0.5, bpm: g.settings.bpm, loop: false)
        g.practised()
    }
}

// MARK: Chords

struct ChordsScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var root = 0
    @State private var symbol = ""
    @State private var selected = 0

    var body: some View {
        let t = g.tuning
        let type = Guitar.chordType(symbol) ?? Guitar.chordTypes[0]
        let voicings = Guitar.voicings(root: root, type: type, tuning: t, maxFret: g.settings.frets)
        let spelled = Guitar.spell(root: root, degrees: type.degrees)
        let name = spelled[0] + type.symbol
        HStack(spacing: 0) {
            List(selection: Binding(get: { symbol }, set: { if let s = $0 { symbol = s; selected = 0 } })) {
                ForEach(Array(Dictionary(grouping: Guitar.chordTypes, by: \.family).keys.sorted { familyOrder($0) < familyOrder($1) }), id: \.self) { fam in
                    Section(fam) {
                        ForEach(Guitar.chordTypes.filter { $0.family == fam }) { ct in
                            HStack {
                                Text(spelled[0] + ct.symbol).font(.system(size: 13, weight: .semibold))
                                Text(ct.name).font(.caption).foregroundStyle(Theme.muted)
                            }
                            .tag(ct.symbol)
                        }
                    }
                }
            }
            .frame(width: 250)
            Divider()
            GuitarPage(title: name, subtitle: "\(type.name)  ·  " + zip(spelled, type.degrees).map { "\($0) (\(Guitar.intervalName($1)))" }.joined(separator: "  ")) {
                HStack(spacing: 12) {
                    KeyPicker(root: Binding(get: { root }, set: { root = $0; selected = 0 }))
                    FavouriteButton(item: SavedMenu.item(chord: root, symbol))
                    Spacer()
                    Button { if voicings.indices.contains(selected) { g.strum(voicings[selected].pitches(t)) } } label: { Label(g.isBass ? "Play" : "Strum", systemImage: "play.fill") }
                        .disabled(voicings.isEmpty)
                }
                if voicings.isEmpty {
                    Text("No shape within four frets plays this chord with its root in the bass in this tuning.").foregroundStyle(Theme.muted)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(Array(voicings.enumerated()), id: \.offset) { i, v in
                                Button { selected = i; g.strum(v.pitches(t)) } label: {
                                    ChordBox(voicing: v, leftHanded: g.settings.leftHanded, name: v.lowest <= 1 ? "Open" : "Fret \(v.lowest)")
                                        .padding(8)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(i == selected ? Theme.accent.opacity(0.18) : Theme.surface))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(i == selected ? Theme.accent : Theme.border))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                let tones = Guitar.wholeNeck(root: root, degrees: type.degrees, tuning: t, frets: g.settings.frets)
                let shape = voicings.indices.contains(selected) ? Set(voicings[selected].frets.enumerated().filter { $0.element >= 0 }.map { "\($0.offset):\($0.element)" }) : []
                let dim = Set(tones.filter { !shape.contains("\($0.string):\($0.fret)") })
                FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded,
                              dots: dots(tones, root: root, degrees: type.degrees, tuning: t, labels: g.settings.labels, dimmed: shape.isEmpty ? [] : dim),
                              summary: "\(name) chord tones on the fretboard") { s, f in g.sound.pluck(g.pitch(s, f)) }
                    .frame(height: 220)
                RoleLegend()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Where it likes to go").font(.headline)
                    ForEach(Guitar.resolutions(root: root, type: type), id: \.self) { r in
                        Button { root = r.root; symbol = r.type.symbol; selected = 0 } label: {
                            HStack(spacing: 10) {
                                Text("→ " + Guitar.chordName(root: r.root, type: r.type)).font(.system(size: 14, weight: .semibold)).frame(width: 90, alignment: .leading)
                                Text(r.why).foregroundStyle(Theme.muted)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear { takeRequest() }
        .onChange(of: g.chordRequest?.root) { takeRequest() }
        .onChange(of: name) { g.remember(SavedMenu.item(chord: root, symbol)) }
    }

    private func takeRequest() {
        if let r = g.chordRequest { root = r.root; symbol = r.symbol; selected = 0; g.chordRequest = nil }
    }

    private func familyOrder(_ f: String) -> Int { ["Triads", "6ths and adds", "7ths", "9ths", "11ths", "13ths", "Altered"].firstIndex(of: f) ?? 99 }
}

// MARK: CAGED

struct CagedScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var minor = false
    @State private var letter: String? = nil
    @State private var showChord = true
    @State private var showArpeggio = true
    @State private var showScale = false

    var body: some View {
        @Bindable var g = g
        let t = g.tuning
        let frets = max(g.settings.frets, 15)
        let shapes = Guitar.caged(root: g.keyRoot, minor: minor, tuning: t).filter { $0.high <= frets }
        let chordDegrees = minor ? ["1", "b3", "5"] : ["1", "3", "5"]
        let scaleDegrees = Guitar.scale(minor ? "Natural minor (Aeolian)" : "Major (Ionian)").degrees
        let picked = shapes.filter { letter == nil || $0.letter == letter }
        let keyName = Guitar.spell(root: g.keyRoot, degrees: ["1"])[0] + (minor ? " minor" : " major")
        GuitarPage(title: "CAGED in \(keyName)", subtitle: "The five open chord shapes, moved up the neck, cover every place to play the chord.") {
            HStack(spacing: 12) {
                KeyPicker(root: $g.keyRoot)
                Picker("Chord", selection: $minor) { Text("Major").tag(false); Text("Minor").tag(true) }.pickerStyle(.segmented).frame(width: 160).labelsHidden()
                Picker("Shape", selection: $letter) {
                    Text("All").tag(String?.none)
                    ForEach(["C", "A", "G", "E", "D"], id: \.self) { Text("\($0) shape").tag(String?.some($0)) }
                }
                .frame(width: 140)
                Toggle("Chord", isOn: $showChord)
                Toggle("Arpeggio", isOn: $showArpeggio)
                Toggle("Scale", isOn: $showScale)
            }
            if shapes.isEmpty {
                Text("CAGED shapes need a tuning with standard tuning's string spacing (standard, or standard moved down).").foregroundStyle(Theme.muted)
            } else {
                var cells: [String: FretDot] = [:]
                let _ = picked.forEach { sh in
                    let lo = max(0, sh.low - 1), hi = sh.high + 1
                    if showScale {
                        for n in Guitar.wholeNeck(root: g.keyRoot, degrees: scaleDegrees, tuning: t, frets: frets) where n.fret >= lo && n.fret <= hi {
                            cells["\(n.string):\(n.fret)"] = dots([n], root: g.keyRoot, degrees: scaleDegrees, tuning: t, labels: g.settings.labels, dimmed: [n])[0]
                        }
                    }
                    if showArpeggio {
                        for n in Guitar.wholeNeck(root: g.keyRoot, degrees: chordDegrees, tuning: t, frets: frets) where n.fret >= lo && n.fret <= hi {
                            var d = dots([n], root: g.keyRoot, degrees: chordDegrees, tuning: t, labels: g.settings.labels)[0]
                            d.dim = showChord
                            cells["\(n.string):\(n.fret)"] = d
                        }
                    }
                    if showChord {
                        for (s, f) in sh.frets.enumerated() where f >= 0 {
                            let pc = (t.notes[s] + f) % 12
                            let deg = chordDegrees.first { (g.keyRoot + Guitar.semitones($0)) % 12 == pc } ?? "1"
                            cells["\(s):\(f)"] = dots([Guitar.FretNote(string: s, fret: f, degree: deg)], root: g.keyRoot, degrees: chordDegrees, tuning: t, labels: g.settings.labels)[0]
                        }
                    }
                }
                FretboardView(tuning: t, frets: frets, leftHanded: g.settings.leftHanded, dots: Array(cells.values),
                              summary: "CAGED shapes of \(keyName)") { s, f in g.sound.pluck(g.pitch(s, f)) }
                    .frame(height: 230)
                RoleLegend()
                HStack(spacing: 12) {
                    ForEach(shapes, id: \.self) { sh in
                        Button { letter = sh.letter; g.sound.strum(sh.frets.enumerated().filter { $0.element >= 0 }.map { t.notes[$0.offset] + $0.element }) } label: {
                            VStack(spacing: 4) {
                                Text("\(sh.letter) shape").font(.system(size: 13, weight: .semibold))
                                Text(sh.low == 0 ? "open" : "frets \(sh.low)-\(sh.high)").font(.caption).foregroundStyle(Theme.muted)
                            }
                            .frame(width: 96, height: 44)
                            .background(RoundedRectangle(cornerRadius: 8).fill(letter == sh.letter ? Theme.accent.opacity(0.22) : Theme.surface))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(letter == sh.letter ? Theme.accent : Theme.border))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Click a shape to hear it. Arpeggio shows every chord note around the shape; Scale adds the \(minor ? "minor" : "major") scale around it.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }
}

// MARK: Identify

struct IdentifyScreen: View {
    @Environment(GuitarModel.self) private var g
    @Environment(\.guitarGo) private var go
    @State private var frets: [Int] = []

    var body: some View {
        let t = g.tuning
        let held = frets.count == t.notes.count ? frets : Array(repeating: -1, count: t.notes.count)
        let matches = Guitar.identify(frets: held, tuning: t)
        let best = matches.first
        let shown: [FretDot] = held.enumerated().filter { $0.element >= 0 }.map { s, f in
            let pc = (t.notes[s] + f) % 12
            if let b = best, let i = b.type.degrees.firstIndex(where: { (b.root + Guitar.semitones($0)) % 12 == pc }) {
                let d = b.type.degrees[i]
                return FretDot(string: s, fret: f, label: Guitar.spell(root: b.root, degrees: b.type.degrees)[i], colour: GuitarColours.of(degree: d))
            }
            return FretDot(string: s, fret: f, label: Guitar.rootNames[pc], colour: GuitarColours.other)
        }
        GuitarPage(title: best?.name ?? "Name a chord", subtitle: "Tap one note on each string you play. Tap it again to take it off.") {
            HStack {
                Button { g.strum(Guitar.Voicing(frets: held, fingers: [], barre: nil).pitches(t)) } label: { Label(g.isBass ? "Play" : "Strum", systemImage: "play.fill") }
                    .disabled(held.allSatisfy { $0 < 0 })
                Button("Clear") { frets = Array(repeating: -1, count: t.notes.count) }
                Spacer()
                if let b = best { FavouriteButton(item: SavedMenu.item(chord: b.root, b.type.symbol)) }
            }
            FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded, dots: shown,
                          muted: Set(held.indices.filter { held[$0] < 0 }), summary: "Fretboard to tap the notes of a chord") { s, f in
                var h = held
                h[s] = h[s] == f ? -1 : f
                frets = h
                if h[s] >= 0 { g.sound.pluck(g.pitch(s, f)) }
            }
            .frame(height: 230)
            HStack(alignment: .top, spacing: 24) {
                if held.contains(where: { $0 >= 0 }) {
                    ChordBox(voicing: Guitar.Voicing(frets: held, fingers: Guitar.fingering(held)?.fingers ?? held.map { _ in 0 }, barre: nil),
                             leftHanded: g.settings.leftHanded, name: best?.name)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if held.filter({ $0 >= 0 }).count < 2 {
                        Text("Tap at least two notes.").foregroundStyle(Theme.muted)
                    } else if matches.isEmpty {
                        Text("No chord in the library has exactly these notes.").foregroundStyle(Theme.muted)
                    } else {
                        Text("Could be").font(.headline)
                        ForEach(matches.prefix(6), id: \.self) { m in
                            Button { g.chordRequest = (m.root, m.type.symbol); go(.chords) } label: {
                                HStack(spacing: 10) {
                                    Text(m.name).font(.system(size: 15, weight: .semibold)).frame(width: 110, alignment: .leading)
                                    Text(m.type.name).foregroundStyle(Theme.muted)
                                    if !m.missing.isEmpty {
                                        Text("no " + m.missing.map { $0 == "1" ? "root" : Guitar.intervalName($0) }.joined(separator: ", "))
                                            .font(.caption).foregroundStyle(Theme.muted)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help("Open \(m.name) in Chords")
                        }
                    }
                }
            }
        }
        .onAppear { if frets.count != t.notes.count { frets = Array(repeating: -1, count: t.notes.count) } }
    }
}
