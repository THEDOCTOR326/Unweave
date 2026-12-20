import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: Metronome

struct MetronomeScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var meter = GuitarSound.meters[2]
    @State private var subdivision = 1
    @State private var accents = true
    @State private var taps: [Date] = []

    var body: some View {
        @Bindable var g = g
        let bpm = Binding(get: { g.settings.bpm }, set: { g.settings.bpm = min(240, max(40, $0.rounded())); g.sound.setBPM(g.settings.bpm) })
        GuitarPage(title: "Metronome") {
            VStack(spacing: 18) {
                Text("\(Int(g.settings.bpm))").font(.system(size: 84, weight: .bold, design: .rounded)).monospacedDigit()
                    .accessibilityLabel("\(Int(g.settings.bpm)) beats a minute")
                HStack(spacing: 14) {
                    Button { bpm.wrappedValue -= 1 } label: { Image(systemName: "minus") }.accessibilityLabel("Slower")
                    Slider(value: bpm, in: 40...240).frame(width: 360).accessibilityLabel("Tempo")
                    Button { bpm.wrappedValue += 1 } label: { Image(systemName: "plus") }.accessibilityLabel("Faster")
                }
                TimelineView(.periodic(from: .now, by: 0.03)) { _ in
                    let beat = g.sound.playing ? Int(g.sound.position) % meter.beats : -1
                    HStack(spacing: 10) {
                        ForEach(0..<meter.beats, id: \.self) { b in
                            Circle().fill(b == beat ? (b == 0 && accents ? Theme.accent : Theme.text) : Theme.raised)
                                .frame(width: b == 0 ? 22 : 16, height: b == 0 ? 22 : 16)
                        }
                    }
                    .frame(height: 26)
                }
                HStack(spacing: 14) {
                    Picker("Time", selection: $meter) { ForEach(GuitarSound.meters) { Text($0.name).tag($0) } }.frame(width: 120)
                    Picker("Clicks", selection: $subdivision) {
                        Text("Beats").tag(1); Text("Eighths").tag(2); Text("Triplets").tag(3); Text("Sixteenths").tag(4)
                    }
                    .frame(width: 170)
                    Toggle("Accents", isOn: $accents)
                    Button("Tap") { tap() }.keyboardShortcut("t", modifiers: [])
                        .help("Tap the tempo (T)")
                }
                Button { g.sound.playing ? g.sound.stop() : start() } label: {
                    Label(g.sound.playing ? "Stop" : "Start", systemImage: g.sound.playing ? "stop.fill" : "play.fill").frame(width: 140)
                }
                .controlSize(.large)
                .keyboardShortcut(.space, modifiers: [])
                Text("In 6/8 and 7/8 each click is an eighth note.").font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
        }
        .onChange(of: meter) { if g.sound.playing { start() } }
        .onChange(of: subdivision) { if g.sound.playing { start() } }
        .onChange(of: accents) { if g.sound.playing { start() } }
        .onDisappear { g.sound.stop() }
    }

    private func start() {
        g.sound.play(notes: [], clicks: GuitarSound.clicks(meter: meter, subdivision: subdivision, accents: accents),
                     beats: Double(meter.beats), bpm: g.settings.bpm, loop: true)
        g.practised()
    }

    /// Tempo from the last few taps; a pause of two seconds starts over.
    private func tap() {
        let now = Date()
        if let last = taps.last, now.timeIntervalSince(last) > 2 { taps = [] }
        taps = Array((taps + [now]).suffix(5))
        guard taps.count >= 2 else { return }
        let gap = taps.last!.timeIntervalSince(taps.first!) / Double(taps.count - 1)
        g.settings.bpm = min(240, max(40, (60 / gap).rounded()))
        g.sound.setBPM(g.settings.bpm)
    }
}

// MARK: Maps

struct MapsScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var map = GuitarMap()
    @State private var colour = 0
    @State private var exported: String?
    /// The neck this map is drawn on: string numbers only mean something with the tuning they were placed on.
    private var t: Guitar.Tuning { map.tuning ?? g.settings.tuning }

    var body: some View {
        HStack(spacing: 0) {
            List {
                Button { map = GuitarMap(tuning: g.tuning); exported = nil } label: { Label("New map", systemImage: "plus") }.buttonStyle(.plain)
                Section("Saved") {
                    if g.progress.maps.isEmpty { Text("None yet").foregroundStyle(Theme.muted) }
                    ForEach(g.progress.maps) { m in
                        Button(m.name) { map = m; exported = nil }.buttonStyle(.plain)
                            .foregroundStyle(m.id == map.id ? Theme.accentText : Theme.text)
                            .contextMenu { Button("Delete", role: .destructive) { g.progress.maps.removeAll { $0.id == m.id } } }
                    }
                }
            }
            .frame(width: 210)
            Divider()
            GuitarPage(title: "Maps", subtitle: "Draw your own diagram: click to place a dot, click it again to remove it.") {
                HStack(spacing: 12) {
                    TextField("Name", text: $map.name).frame(width: 220)
                    Button("Save") { save() }
                    Button("Export PDF…") { export() }
                    Spacer()
                    Menu("Start from") {
                        Button("Current scale (\(Guitar.rootNames[g.keyRoot]) \(g.scaleName))") { seedScale() }
                        Button("Clear") { map.dots = []; map.muted = [] }
                    }
                    .frame(width: 130)
                }
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        ForEach(0..<GuitarColours.palette.count, id: \.self) { i in
                            Circle().fill(GuitarColours.palette[i]).frame(width: 22, height: 22)
                                .overlay(Circle().stroke(Theme.text, lineWidth: i == colour ? 2.5 : 0))
                                .onTapGesture { colour = i }
                                .accessibilityLabel("Colour \(i + 1)")
                                .accessibilityAddTraits(i == colour ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    Picker("Labels", selection: $map.labels) { ForEach(GuitarMap.MapLabel.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 170)
                    if map.labels == .intervals { KeyPicker(root: $map.root) }
                    Stepper("Frets: \(map.lastFret)", value: $map.lastFret, in: 4...24).frame(width: 120)
                    Toggle("Upright", isOn: $map.vertical)
                }
                HStack(spacing: 8) {
                    Text("Mute strings:").foregroundStyle(Theme.muted)
                    ForEach(t.notes.indices, id: \.self) { s in
                        Toggle(Guitar.rootNames[t.notes[s] % 12], isOn: Binding(get: { map.muted.contains(s) }, set: { if $0 { map.muted.insert(s) } else { map.muted.remove(s) } }))
                            .toggleStyle(.button)
                    }
                }
                MapCanvas(map: map, tuning: t, leftHanded: g.settings.leftHanded) { s, f in place(s, f) }
                    .frame(width: map.vertical ? 280 : nil, height: map.vertical ? 520 : 230)
                if let exported { Text(exported).font(.caption).foregroundStyle(Theme.muted) }
            }
        }
        .onAppear { if map.tuning == nil && !g.progress.maps.contains(where: { $0.id == map.id }) { map.tuning = g.tuning } }
    }

    private func place(_ s: Int, _ f: Int) {
        if let i = map.dots.firstIndex(where: { $0.string == s && $0.fret == f }) {
            if map.dots[i].colour == colour { map.dots.remove(at: i) } else { map.dots[i].colour = colour }
        } else {
            map.dots.append(MapDot(string: s, fret: f, colour: colour))
            map.muted.remove(s)
            g.sound.pluck(t.notes[s] + f)
        }
    }

    private func seedScale() {
        let scale = Guitar.scale(g.scaleName)
        map.root = g.keyRoot
        map.dots = Guitar.wholeNeck(root: g.keyRoot, degrees: scale.degrees, tuning: t, frets: map.lastFret).map { n in
            let role = Guitar.role(n.degree)
            return MapDot(string: n.string, fret: n.fret, colour: role == .root ? 0 : (role == .third ? 1 : (role == .fifth ? 2 : (role == .seventh ? 3 : 7))))
        }
        if map.name == "Untitled map" { map.name = "\(Guitar.rootNames[g.keyRoot]) \(g.scaleName)" }
    }

    private func save() {
        if let i = g.progress.maps.firstIndex(where: { $0.id == map.id }) { g.progress.maps[i] = map } else { g.progress.maps.append(map) }
    }

    @MainActor private func export() {
        let name = SaveLocation.fileName(map.name.isEmpty ? "Map" : map.name) + ".pdf"
        var url: URL
        if let dir = SaveLocation.testFolder {
            url = SaveLocation.unique(dir.appendingPathComponent(name))
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = name
            guard panel.runModal() == .OK, let picked = panel.url else { return }
            url = picked
        }
        let page = VStack(alignment: .leading, spacing: 12) {
            Text(map.name).font(.system(size: 20, weight: .bold)).foregroundStyle(.black)
            Text("Tuning: \(t.name) (\(t.notes.map { Guitar.rootNames[$0 % 12] }.joined(separator: " ")))").font(.caption).foregroundStyle(.gray)
            MapCanvas(map: map, tuning: t, leftHanded: g.settings.leftHanded, printing: true)
                .frame(width: map.vertical ? 300 : 720, height: map.vertical ? 600 : 240)
        }
        .padding(36)
        .background(Color.white)
        let renderer = ImageRenderer(content: page)
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            ok = true
        }
        exported = ok ? "Saved \(url.lastPathComponent)" : "Couldn't save the PDF there."
        if ok { SaveLocation.reveal([url]) }
    }
}

/// A map drawn on the fretboard, in the window's colours, and dark on white when printed.
struct MapCanvas: View {
    @Environment(\.colorScheme) private var scheme
    let map: GuitarMap
    let tuning: Guitar.Tuning
    var leftHanded = false
    var printing = false
    var onTap: ((Int, Int) -> Void)? = nil

    var body: some View {
        let names = (0..<12).map { Guitar.rootNames[$0] }
        let fingers = Dictionary(map.dots.map { ($0.string, $0) }, uniquingKeysWith: { a, b in a.fret < b.fret ? a : b })
        let lowest = map.dots.filter { $0.fret > 0 }.map(\.fret).min() ?? 1
        let shown = map.dots.filter { $0.string < tuning.notes.count }.map { d -> FretDot in // never reach past the neck's strings
            let pc = (tuning.notes[d.string] + d.fret) % 12
            let label: String
            switch map.labels {
            case .names: label = names[pc]
            case .intervals: label = Guitar.intervalName(["1", "b2", "2", "b3", "3", "4", "b5", "5", "b6", "6", "b7", "7"][((pc - map.root) % 12 + 12) % 12])
            case .fingers: label = d.fret == 0 ? "0" : (fingers[d.string]?.fret == d.fret ? "\(min(4, d.fret - lowest + 1))" : "")
            case .none: label = ""
            }
            return FretDot(string: d.string, fret: d.fret, label: label, colour: GuitarColours.palette[d.colour % GuitarColours.palette.count])
        }
        FretboardView(tuning: tuning, frets: map.lastFret, leftHanded: leftHanded, vertical: map.vertical, dots: shown, muted: map.muted,
                      ink: printing ? .black : Theme.text, summary: "\(map.name): \(map.dots.count) dots", onTap: onTap)
            .colorScheme(printing ? .light : scheme)
            .background(printing ? Color.white : Color.clear)
    }
}

// MARK: Settings

struct GuitarSettingsScreen: View {
    @Environment(GuitarModel.self) private var g

    var body: some View {
        @Bindable var g = g
        let names = (24...76).map { m in (m, Guitar.rootNames[m % 12] + "\(m / 12 - 1)") }
        GuitarPage(title: "Settings") {
            Form {
                Section("Tuning") {
                  if g.isBass {
                    Picker("Bass", selection: $g.settings.bassStrings) { Text("4 strings (E A D G)").tag(4); Text("5 strings (B E A D G)").tag(5) }
                  } else {
                    Picker("Preset", selection: Binding(get: { Guitar.tunings.first { $0.notes == g.settings.tuning.notes }?.id ?? "custom" },
                                                        set: { id in if let t = Guitar.tunings.first(where: { $0.id == id }) { g.settings.tuning = t } })) {
                        ForEach(Guitar.tunings) { Text($0.name).tag($0.id) }
                        if !Guitar.tunings.contains(where: { $0.notes == g.settings.tuning.notes }) { Text("Custom").tag("custom") }
                    }
                    HStack(spacing: 8) {
                        Text("Strings, low to high:")
                        ForEach(g.settings.tuning.notes.indices, id: \.self) { s in
                            Picker("String \(g.settings.tuning.notes.count - s)", selection: Binding(get: { g.settings.tuning.notes[s] }, set: { v in
                                var t = g.settings.tuning
                                t.notes[s] = v
                                t.name = Guitar.tunings.first { $0.notes == t.notes }?.name ?? "Custom"
                                g.settings.tuning = t
                            })) { ForEach(names, id: \.0) { Text($0.1).tag($0.0) } }
                            .labelsHidden().frame(width: 74)
                        }
                    }
                  }
                    Button("Play open strings") {
                        let hits = g.tuning.notes.enumerated().map { GuitarSound.Hit(beat: Double($0.offset), key: $0.element, velocity: 100, duration: 0.95) }
                        g.sound.play(notes: hits, clicks: [], beats: Double(hits.count), bpm: 90, loop: false)
                    }
                }
                Section("Fretboard") {
                    Toggle("Left-handed (mirror the neck and chord boxes)", isOn: $g.settings.leftHanded)
                    Picker("Frets shown", selection: $g.settings.frets) { Text("15").tag(15); Text("22").tag(22); Text("24").tag(24) }
                    Picker("Labels", selection: $g.settings.labels) { ForEach(LabelMode.allCases) { Text($0.rawValue).tag($0) } }
                }
                Section("Sound") {
                    if !g.isBass { Picker("Guitar", selection: $g.settings.voice) { ForEach(GuitarSound.Voice.allCases.filter { $0 != .bass }) { Text($0.rawValue).tag($0) } } }
                    Slider(value: Binding(get: { Double(g.sound.volume) }, set: { g.sound.volume = Float($0) }), in: 0...1) { Text("Volume") }
                    Text("Sounds come from the instruments built into macOS.").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 720)
        }
    }
}
