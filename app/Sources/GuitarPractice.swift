import SwiftUI

// MARK: Drills

struct DrillsScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var kind = GuitarDrill.Kind.nameNote
    @State private var level = 1
    @State private var question: GuitarDrill.Question?
    @State private var round = 0
    @State private var right = 0
    @State private var started = Date()
    @State private var feedback: (ok: Bool, string: Int, fret: Int)?
    @State private var result: (score: Int, seconds: Double, best: Bool)?

    var body: some View {
        let t = g.tuning
        GuitarPage(title: kind.rawValue, subtitle: kind.how) {
            HStack(spacing: 12) {
                Picker("Drill", selection: $kind) { ForEach(GuitarDrill.Kind.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 380).labelsHidden()
                Picker("Level", selection: $level) { ForEach(1...3, id: \.self) { Text(GuitarDrill.levels[$0]!).tag($0) } }.frame(width: 290)
                Spacer()
                Button(question == nil ? "Start" : "Restart") { start() }.keyboardShortcut(.return, modifiers: [])
            }
            .disabled(false)
            if let q = question {
                Text("Question \(round + 1) of \(GuitarDrill.rounds)  ·  \(right) right").foregroundStyle(Theme.muted)
                Text(prompt(q)).font(.system(size: 20, weight: .semibold))
                FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded, dots: shown(q),
                              highlightString: kind == .stringDrill ? q.string : nil, summary: prompt(q)) { s, f in
                    guard kind != .nameNote, feedback == nil else { return }
                    answer(GuitarDrill.isRight(kind, q, string: s, fret: f, tuning: t, level: level, frets: g.settings.frets), s, f)
                }
                .frame(height: 230)
                if kind == .nameNote {
                    HStack(spacing: 10) {
                        ForEach(q.choices, id: \.self) { pc in
                            Button { if feedback == nil { answer(pc == q.pc, q.string, q.fret) } } label: {
                                Text(Guitar.pickerNames[pc]).font(.system(size: 16, weight: .semibold)).frame(width: 90, height: 34)
                            }
                        }
                    }
                }
                if let f = feedback {
                    Label(f.ok ? "Right" : "Not quite: it's \(Guitar.pickerNames[q.pc])", systemImage: f.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(f.ok ? Theme.success : Theme.danger).font(.headline)
                }
            } else if let r = result {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(r.score) of \(GuitarDrill.rounds) in \(Int(r.seconds)) seconds").font(.system(size: 26, weight: .bold))
                    if r.best { Label("New personal best", systemImage: "star.fill").foregroundStyle(Theme.accentText) }
                    Button("Again") { start() }
                }
            } else {
                bestLine
            }
        }
        .onChange(of: kind) { question = nil; result = nil }
        .onChange(of: level) { question = nil; result = nil }
    }

    private var bestLine: some View {
        let b = g.progress.drillBests[g.bestKey("\(kind.rawValue)|\(level)")]
        return Text(b.map { "Your best: \($0.score) of \(GuitarDrill.rounds) in \(Int($0.seconds)) seconds" } ?? "Ten questions. Your best score and time are kept.")
            .foregroundStyle(Theme.muted)
    }

    private func prompt(_ q: GuitarDrill.Question) -> String {
        let note = Guitar.pickerNames[q.pc]
        switch kind {
        case .nameNote: return "Which note is this?"
        case .findNote: return "Find \(note) (frets 0-\(GuitarDrill.maxFret(level: level, frets: g.settings.frets)))"
        case .stringDrill: return "Find \(note) on the \(Guitar.rootNames[g.tuning.notes[q.string] % 12]) string"
        }
    }

    private func shown(_ q: GuitarDrill.Question) -> [FretDot] {
        var out: [FretDot] = []
        if kind == .nameNote { out.append(FretDot(string: q.string, fret: q.fret, label: "?", colour: Theme.accent)) }
        if let f = feedback {
            out.append(FretDot(string: f.string, fret: f.fret, label: f.ok ? "✓" : "✗", colour: f.ok ? Theme.success : Theme.danger))
            if !f.ok && kind != .nameNote {
                out.append(FretDot(string: q.string, fret: q.fret, label: Guitar.pickerNames[q.pc].components(separatedBy: "/")[0], colour: Theme.success))
            }
        }
        return out
    }

    private func start() {
        var rng = SystemRandomNumberGenerator()
        round = 0; right = 0; result = nil; feedback = nil; started = Date()
        question = GuitarDrill.question(kind, level: level, tuning: g.tuning, frets: g.settings.frets, using: &rng)
    }

    private func answer(_ ok: Bool, _ s: Int, _ f: Int) {
        if ok { right += 1 }
        feedback = (ok, s, f)
        if let q = question { g.sound.pluck(g.pitch(q.string, q.fret)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 0.6 : 1.4)) { next() }
    }

    private func next() {
        feedback = nil
        round += 1
        guard round < GuitarDrill.rounds else { finish(); return }
        var rng = SystemRandomNumberGenerator()
        question = GuitarDrill.question(kind, level: level, tuning: g.tuning, frets: g.settings.frets, using: &rng)
    }

    private func finish() {
        let secs = Date().timeIntervalSince(started)
        let key = g.bestKey("\(kind.rawValue)|\(level)")
        let old = g.progress.drillBests[key]
        let best = old == nil || right > old!.score || (right == old!.score && secs < old!.seconds)
        if best { g.progress.drillBests[key] = DrillBest(score: right, seconds: secs) }
        g.practised()
        result = (right, secs, best)
        question = nil
    }
}

// MARK: Exercises

struct ExercisesScreen: View {
    @Environment(GuitarModel.self) private var g
    @State private var picked = GuitarExercise.all[0].id
    @State private var clickOn = true

    var body: some View {
        @Bindable var g = g
        let t = g.tuning
        let ex = GuitarExercise.all.first { $0.id == picked } ?? GuitarExercise.all[0]
        let notes = ex.notes(g.keyRoot, t)
        HStack(spacing: 0) {
            List(selection: $picked) {
                ForEach(GuitarExercise.groups, id: \.self) { group in
                    Section(group) {
                        ForEach(GuitarExercise.all.filter { $0.group == group }) { e in
                            HStack {
                                Text(e.name)
                                Spacer()
                                if let b = g.progress.exerciseBests[g.bestKey(e.id)] { Text("\(b)").font(.caption).foregroundStyle(Theme.accentText) }
                            }
                            .tag(e.id)
                        }
                    }
                }
            }
            .frame(width: 260)
            Divider()
            GuitarPage(title: ex.name, subtitle: ex.about) {
                HStack(spacing: 12) {
                    if ex.inKey { KeyPicker(root: $g.keyRoot) }
                    Stepper("\(Int(g.settings.bpm)) BPM", value: $g.settings.bpm, in: 40...240, step: 2).frame(width: 140)
                        .onChange(of: g.settings.bpm) { g.sound.setBPM(g.settings.bpm) }
                    Toggle("Click", isOn: $clickOn)
                    Spacer()
                    Button { g.sound.playing ? g.sound.stop() : play(notes) } label: {
                        Label(g.sound.playing ? "Stop" : "Play along", systemImage: g.sound.playing ? "stop.fill" : "play.fill")
                    }
                    .keyboardShortcut(.space, modifiers: [])
                }
                TimelineView(.periodic(from: .now, by: 0.05)) { _ in
                    let i = g.sound.playing && !notes.isEmpty ? Int(g.sound.position) % notes.count : -1
                    let order = Dictionary(notes.enumerated().map { ("\($0.element.string):\($0.element.fret)", $0.offset + 1) }, uniquingKeysWith: { a, _ in a })
                    let shown = notes.enumerated().reduce(into: [String: FretDot]()) { acc, e in
                        let n = e.element
                        let cell = "\(n.string):\(n.fret)"
                        guard acc[cell] == nil || e.offset == i else { return }
                        acc[cell] = FretDot(string: n.string, fret: n.fret, label: g.settings.labels == .none ? "" : "\(order[cell] ?? 0)",
                                            colour: e.offset == i ? Theme.accent : GuitarColours.of(degree: n.degree.isEmpty ? "2" : n.degree), dim: i >= 0 && e.offset != i)
                    }
                    FretboardView(tuning: t, frets: g.settings.frets, leftHanded: g.settings.leftHanded, dots: Array(shown.values),
                                  summary: "\(ex.name): \(notes.count) notes") { s, f in g.sound.pluck(g.pitch(s, f)) }
                        .frame(height: 230)
                }
                Text("Numbers show where each note first comes in the exercise. One note per click.").font(.caption).foregroundStyle(Theme.muted)
                HStack(spacing: 14) {
                    Button { g.progress.exerciseBests[g.bestKey(ex.id)] = max(g.progress.exerciseBests[g.bestKey(ex.id)] ?? 0, Int(g.settings.bpm)); g.practised() } label: {
                        Label("Felt clean at \(Int(g.settings.bpm)) BPM", systemImage: "checkmark.seal")
                    }
                    if let b = g.progress.exerciseBests[g.bestKey(ex.id)] { Text("Best clean tempo: \(b) BPM").foregroundStyle(Theme.muted) }
                }
            }
        }
        .onChange(of: picked) { g.sound.stop() }
        .onDisappear { g.sound.stop() }
    }

    private func play(_ notes: [Guitar.FretNote]) {
        let hits = notes.enumerated().map { GuitarSound.Hit(beat: Double($0.offset), key: g.pitch($0.element.string, $0.element.fret), velocity: 95, duration: 0.9) }
        let four = GuitarSound.meters[2]
        let bars = (notes.count + 3) / 4
        let clicks: [GuitarSound.Hit] = clickOn ? (0..<bars).flatMap { b in GuitarSound.clicks(meter: four, subdivision: 1, accents: true).map { h -> GuitarSound.Hit in var h = h; h.beat += Double(b * 4); return h } } : []
        g.sound.play(notes: hits, clicks: clicks, beats: Double(bars * 4), bpm: g.settings.bpm, loop: true)
    }
}

// MARK: Today

struct TodayScreen: View {
    @Environment(GuitarModel.self) private var g
    @Environment(\.guitarGo) private var go

    var body: some View {
        let day = GuitarProgress.day()
        let seed = day.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        let drill = GuitarDrill.Kind.allCases[seed % 3]
        let level = 1 + (seed / 3) % 3
        let ex = GuitarExercise.all[seed % GuitarExercise.all.count]
        let key = (seed / 7) % 12
        let scale = Guitar.scales[(seed / 5) % 6]
        let prog = Guitar.library[seed % Guitar.library.count]
        let done = g.progress.days.contains(day)
        GuitarPage(title: "Today", subtitle: done ? "You've practised today. Keep going, or come back tomorrow." : "A short session, about fifteen minutes. A new one each day.") {
            card("Warm up", ex.name, ex.about, "Exercises") { go(.exercises) }
            card("Learn a scale", "\(Guitar.rootNames[key]) \(scale.name)", "Play it in each position, slowly, then try it with the triads.", "Scales") {
                g.keyRoot = key; g.scaleName = scale.name; go(.scales)
            }
            card("Drill the neck", drill.rawValue, GuitarDrill.levels[level]!, "Drills") { go(.drills) }
            card("Play a progression", prog.name, prog.numerals.joined(separator: " – ") + " in \(Guitar.rootNames[key])", "Progressions") {
                g.keyRoot = key; g.openProgression = prog; go(.progressions)
            }
        }
    }

    private func card(_ step: String, _ title: String, _ detail: String, _ button: String, _ go: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(step.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(Theme.accentText)
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(detail).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Open \(button)", action: go)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

// MARK: Progress

struct ProgressScreen: View {
    @Environment(GuitarModel.self) private var g

    var body: some View {
        GuitarPage(title: "Progress") {
            HStack(spacing: 14) {
                stat("\(g.streak)", g.streak == 1 ? "day in a row" : "days in a row")
                stat("\(g.progress.days.count)", "days practised")
                stat("\(g.progress.progressions.count)", "saved progressions")
                stat("\(g.progress.maps.count)", "saved maps")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Drill bests").font(.headline)
                ForEach(GuitarDrill.Kind.allCases) { k in
                    HStack(spacing: 18) {
                        Text(k.rawValue).frame(width: 130, alignment: .leading)
                        ForEach(1...3, id: \.self) { l in
                            let b = g.progress.drillBests[g.bestKey("\(k.rawValue)|\(l)")]
                            Text("Level \(l): " + (b.map { "\($0.score)/\(GuitarDrill.rounds), \(Int($0.seconds)) s" } ?? "—"))
                                .foregroundStyle(b == nil ? Theme.muted : Theme.text).frame(width: 150, alignment: .leading)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Clean tempos").font(.headline)
                let tempos = g.progress.exerciseBests.filter { $0.key.hasSuffix("|bass") == g.isBass }.sorted { $0.key < $1.key }
                if tempos.isEmpty { Text("Mark an exercise as clean to see it here.").foregroundStyle(Theme.muted) }
                ForEach(tempos, id: \.key) { e in
                    HStack { Text(e.key.replacingOccurrences(of: "|bass", with: "")).frame(width: 300, alignment: .leading); Text("\(e.value) BPM").foregroundStyle(Theme.accentText) }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Recently opened").font(.headline)
                if g.progress.recents.isEmpty { Text("Nothing yet.").foregroundStyle(Theme.muted) }
                Text(g.progress.recents.prefix(10).map(SavedMenu.title).joined(separator: "  ·  ")).foregroundStyle(Theme.muted)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 30, weight: .bold))
            Text(label).foregroundStyle(Theme.muted)
        }
        .padding(16).frame(width: 170, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
    }
}
