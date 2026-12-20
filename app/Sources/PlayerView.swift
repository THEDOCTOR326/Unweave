import AppKit
import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case chords = "Chords", lyrics = "Lyrics", practice = "Practice"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .chords: return "pianokeys"
        case .lyrics: return "text.quote"
        case .practice: return "target"
        }
    }
}

struct PlayerView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: InspectorTab = .chords

    var body: some View {
        let p = model.player
        VStack(spacing: 0) {
            PlayerHeader()
            Divider().overlay(Theme.border)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    TimelineStrip().frame(height: 150).padding(.horizontal, 16).padding(.top, 12)
                    MixerList().padding(.top, 8)
                    if model.scalesOpen {
                        Divider().overlay(Theme.border)
                        ScaleStrip()
                    }
                }
                Divider().overlay(Theme.border)
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        // Icon above word, as macOS's segmented control shows only one of the two.
                        HStack(spacing: 2) {
                            ForEach(InspectorTab.allCases) { t in
                                Button { tab = t } label: {
                                    VStack(spacing: 2) {
                                        Image(systemName: t.icon).font(.system(size: 13))
                                        Text(t.rawValue).font(.system(size: 10, weight: .medium))
                                    }
                                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tab == t ? Theme.raised : .clear))
                                    .foregroundStyle(tab == t ? Theme.text : Theme.muted)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(tab == t ? .isSelected : [])
                            }
                        }
                        Toggle(isOn: Bindable(model).scalesOpen) { Label("Scales", systemImage: "music.quarternote.3") }
                            .toggleStyle(.button)
                            .help(model.scalesOpen ? "Hide the scales" : "Show scales for this song's key")
                    }
                    .padding(12)
                    switch tab {
                    case .chords: ChordsPanel()
                    case .lyrics: LyricsPanel()
                    case .practice: PracticePanel()
                    }
                }
                .frame(width: 320)
                .background(Theme.surface)
            }
            Divider().overlay(Theme.border)
            TransportBar()
        }
        .overlay {
            if let e = p.errorText {
                Text(e).padding().background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised)).foregroundStyle(Theme.danger)
            }
        }
    }
}

// MARK: header

struct PlayerHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.player
        let song = model.song(model.openSongID)
        HStack(spacing: 14) {
            Button {
                model.persistPractice()
                p.pause()
                model.openSongID = nil
            } label: { Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)) }
                .buttonStyle(.plain).help("Back to library")
            VStack(alignment: .leading, spacing: 2) {
                Text(song?.title ?? p.title).font(.system(size: 18, weight: .bold)).lineLimit(1)
                HStack(spacing: 6) {
                    if let a = song?.artist, !a.isEmpty { Text(a) }
                    if let s = song, s.status.isBusy {
                        ProgressView().controlSize(.small)
                        Text("\(s.stage ?? "Working…") · playing the original meanwhile").foregroundStyle(Theme.accentText)
                    }
                }.font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer()
            if let a = p.analysis {
                badge("KEY", keyText(a.key, transpose: p.practice.semitones))
                badge("BPM", String(format: "%.0f", p.effectiveBPM) + (p.practice.speed != 1 ? " (\(Int(a.bpm.rounded())))" : ""))
                badge("TIME", "\(a.beatsPerBar)/4")
                SectionBadge()
            }
            Button { model.separationSheetFor = model.openSongID } label: { Label("Separate", systemImage: "scissors") }
                .buttonStyle(PillButtonStyle()).help("Pull out more parts")
            Button { model.exportSheetOpen = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    func keyText(_ k: KeyInfo, transpose: Int) -> String {
        let flats = ChordTheory.useFlats(keyRoot: k.root, mode: k.mode, transpose: transpose)
        let names = flats ? ChordTheory.flats : ChordTheory.sharps
        let r = ((k.root + transpose) % 12 + 12) % 12
        return names[r] + (k.mode == "minor" ? "m" : "")
    }

    func badge(_ title: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.raised))
    }
}

struct SectionBadge: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let p = model.player
        let s = p.section(at: p.currentTime)
        VStack(spacing: 1) {
            Text("SECTION").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
            Text(s?.label ?? "–").font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }
        .frame(minWidth: 70)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.raised))
    }
}

// MARK: timeline (waveform, sections, chords, loop, playhead)

struct TimelineStrip: View {
    @Environment(AppModel.self) private var model
    @State private var dragStart: Double? = nil

    var body: some View {
        let p = model.player
        GeometryReader { geo in
            let w = geo.size.width
            let dur = max(0.01, p.duration)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10).fill(Theme.surface)
                VStack(spacing: 4) {
                    // Full width from the left edge: sized by their own labels, the lanes were centred and drawn too far right.
                    SectionLane(width: w).frame(width: w, height: 18, alignment: .leading)
                    WaveformCanvas(peaks: p.overview.isEmpty ? (p.peaks.values.first ?? []) : p.overview, color: Theme.accent.opacity(0.85))
                        .frame(height: 86)
                    ChordLane(width: w).frame(width: w, height: 24, alignment: .leading)
                }
                .padding(.vertical, 8)
                LoopOverlay(width: w, height: geo.size.height)
                MarkerFlags(width: w, height: geo.size.height)
                Playhead(width: w, height: geo.size.height)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let t = Double(g.location.x / w) * dur
                        if dragStart == nil { dragStart = Double(g.startLocation.x / w) * dur }
                        if abs(g.translation.width) > 6, let s = dragStart {
                            p.setLoop(p.snap(s), p.snap(t), enable: true)
                        }
                    }
                    .onEnded { g in
                        if abs(g.translation.width) <= 6 { p.seek(to: Double(g.location.x / w) * dur) }
                        else if let l = p.practice.loop { p.seek(to: l.start) }
                        dragStart = nil
                    }
            )
        }
    }
}

/// Thin flags on the timeline for the song's markers; click one to jump there.
struct MarkerFlags: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        let dur = max(0.01, model.player.duration)
        ZStack(alignment: .topLeading) {
            ForEach(model.openMarkers) { m in
                let x = CGFloat(m.time / dur) * width
                VStack(spacing: 0) {
                    Image(systemName: "flag.fill").font(.system(size: 9)).foregroundStyle(Theme.text)
                    Rectangle().fill(Theme.text.opacity(0.55)).frame(width: 1)
                }
                .frame(width: 14, height: height - 12)
                .contentShape(Rectangle())
                .offset(x: x - 7, y: 6)
                .onTapGesture { model.player.seek(to: m.time) }
                .help("\(m.label) · \(Theme.time(m.time))")
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

struct WaveformCanvas: View {
    let peaks: [Float]
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            guard !peaks.isEmpty else { return }
            let cols = max(1, Int(size.width / 2))
            let per = Double(peaks.count) / Double(cols)
            let mid = size.height / 2
            var path = Path()
            for c in 0..<cols {
                let a = Int(Double(c) * per), b = min(peaks.count, max(a + 1, Int(Double(c + 1) * per)))
                var m: Float = 0
                for i in a..<b where peaks[i] > m { m = peaks[i] }
                let h = max(0.5, CGFloat(min(1, m * 1.4)) * mid)
                path.addRect(CGRect(x: CGFloat(c) * 2, y: mid - h, width: 1.4, height: h * 2))
            }
            ctx.fill(path, with: .color(color))
        }
    }
}

struct SectionLane: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat
    @State private var renaming: Int? = nil
    @State private var nameText = ""

    var body: some View {
        let p = model.player
        let dur = max(0.01, p.duration)
        let edits = model.song(model.openSongID)?.sectionEdits ?? [:]
        ZStack(alignment: .leading) {
            ForEach(Array((p.analysis?.sections ?? []).enumerated()), id: \.offset) { i, s in
                let x = CGFloat(s.start / dur) * width
                let w = CGFloat((s.end - s.start) / dur) * width
                Text(s.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(width: max(0, w - 2), height: 16, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(i % 2 == 0 ? Theme.raised : Theme.border))
                    .contentShape(Rectangle())
                    .offset(x: x)
                    .onTapGesture(count: 2) { p.loopSection(s) }
                    .contextMenu {
                        Button("Loop this section") { p.loopSection(s) }
                        Button("Rename…") { nameText = s.label; renaming = i }
                        if edits[String(i)] != nil {
                            Button("Use the detected name (\(i < p.sectionAutoLabels.count ? p.sectionAutoLabels[i] : ""))") {
                                model.renameSection(i, to: "")
                            }
                        }
                    }
                    .help("Double-click to loop. Right-click to rename.")
            }
        }
        .padding(.horizontal, 0)
        .alert("Rename section", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Rename") { if let i = renaming { model.renameSection(i, to: nameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Detected sections are a best guess. Name it what your band calls it.")
        }
    }
}

struct ChordLane: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat
    var body: some View {
        let p = model.player
        let dur = max(0.01, p.duration)
        let flats = ChordTheory.useFlats(keyRoot: p.analysis?.key.root, mode: p.analysis?.key.mode, transpose: p.practice.semitones)
        ZStack(alignment: .leading) {
            ForEach(Array((p.analysis?.chords ?? []).enumerated()), id: \.offset) { _, c in
                if c.root != nil {
                    let x = CGFloat(c.start / dur) * width
                    let w = CGFloat((c.end - c.start) / dur) * width
                    Text(ChordTheory.label(root: c.root, quality: c.quality, transpose: p.practice.semitones, level: .full, flats: flats))
                        .font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: max(0, w - 1), height: 20)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Theme.raised))
                        .offset(x: x)
                }
            }
        }
    }
}

struct LoopOverlay: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat, height: CGFloat
    var body: some View {
        let p = model.player
        let dur = max(0.01, p.duration)
        if let l = p.practice.loop {
            let x = CGFloat(l.start / dur) * width
            let w = CGFloat((l.end - l.start) / dur) * width
            Rectangle()
                .fill(Theme.accent.opacity(p.practice.loopOn ? 0.16 : 0.06))
                .overlay(alignment: .leading) { Rectangle().fill(Theme.accent).frame(width: 2) }
                .overlay(alignment: .trailing) { Rectangle().fill(Theme.accent).frame(width: 2) }
                .frame(width: max(2, w), height: height)
                .offset(x: x)
                .allowsHitTesting(false)
        }
    }
}

struct Playhead: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat, height: CGFloat
    var body: some View {
        let p = model.player
        let x = CGFloat(p.currentTime / max(0.01, p.duration)) * width
        Rectangle().fill(Theme.text).frame(width: 2, height: height).offset(x: x - 1).allowsHitTesting(false)
    }
}

// MARK: mixer

struct MixerList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let p = model.player
        ScrollView {
            VStack(spacing: 4) {
                HStack {
                    Text(p.tracks.count == 1 && p.tracks.first?.kind == .original ? "Original (not split yet)" : "\(p.tracks.count) parts")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Reset mix") { p.resetMix() }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 4)
                ForEach(p.tracks) { t in StemRow(kind: t.kind) }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
    }
}

struct StemRow: View {
    @Environment(AppModel.self) private var model
    let kind: StemKind

    var body: some View {
        let p = model.player
        let m = p.mix(kind)
        let anySolo = p.tracks.contains { p.mix($0.kind).solo }
        let audible = anySolo ? m.solo : !m.mute
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(kind.color).frame(width: 4, height: 36)
            PartIcon(kind: kind).foregroundStyle(kind.color).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(audible ? Theme.text : Theme.muted)
                let midiState = model.writingMIDI(kind)
                if midiState.running || midiState.waiting {
                    Text(midiState.running ? "Writing MIDI \(Int(model.cleanProgress * 100))%" : "Waiting to write MIDI")
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.accentText)
                } else if let what = model.cleaning(kind) {
                    Text(model.isCleaningNow(kind) ? "Cleaning \(Int(model.cleanProgress * 100))%" : "Waiting to clean (\(what))")
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.accentText)
                } else if let done = model.song(model.openSongID)?.cleanups?[kind.rawValue], !done.isEmpty {
                    Text("no " + done.joined(separator: ", no ")).font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.success)
                        .help("Cleaned up. Right-click to undo.")
                } else if m.cueOnly && p.outputPlan.cue {
                    Text("cue feed only").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.accentText)
                        .help("Plays only on the cue outputs. Right-click to change.")
                }
            }
            .frame(width: 104, alignment: .leading)
            Button { p.setMix(kind) { $0.mute.toggle() } } label: {
                Image(systemName: m.mute ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 16)
            }
                .buttonStyle(PillButtonStyle(on: m.mute, tint: Theme.danger)).help("Mute")
                .accessibilityLabel("Mute \(kind.title)").accessibilityAddTraits(m.mute ? .isSelected : [])
            Button { p.setMix(kind) { $0.solo.toggle() } } label: { Image(systemName: "headphones").frame(width: 16) }
                .buttonStyle(PillButtonStyle(on: m.solo, tint: Theme.solo, onText: .black)).help("Solo (⌥-click: solo only this)")
                .accessibilityLabel("Solo \(kind.title)").accessibilityAddTraits(m.solo ? .isSelected : [])
                .simultaneousGesture(TapGesture().modifiers(.option).onEnded { p.soloOnly(kind) })
            Slider(value: Binding(get: { m.volume }, set: { v in p.setMix(kind) { $0.volume = v } }), in: 0...1.5)
                .frame(minWidth: 70, maxWidth: 130).tint(kind.color)
            Slider(value: Binding(get: { m.pan }, set: { v in p.setMix(kind) { $0.pan = abs(v) < 0.05 ? 0 : v } }), in: -1...1)
                .frame(minWidth: 40, maxWidth: 56).help("Pan")
            MeterBar(kind: kind)
            ZStack(alignment: .leading) {
                WaveformCanvas(peaks: p.peaks[kind] ?? [], color: kind.color.opacity(audible ? 0.8 : 0.25))
                GeometryReader { g in
                    Rectangle().fill(Theme.text.opacity(0.7)).frame(width: 1)
                        .offset(x: CGFloat(p.currentTime / max(0.01, p.duration)) * g.size.width)
                }
            }
            .frame(minWidth: 80)
            .frame(height: 34)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .contextMenu {
            Button("Solo only this") { p.soloOnly(kind) }
            Button("Mute only this") { p.setMix(kind) { $0.mute = true } }
            Button("Reset this part") { p.setMix(kind) { $0 = StemMix() } }
            if p.outputPlan.cue {
                Toggle("Cue feed only", isOn: Binding(get: { p.mix(kind).cueOnly },
                                                      set: { on in p.setMix(kind) { $0.cue = on ? true : nil } }))
            }
            Divider()
            Menu("Clean up") {
                Button("Remove reverb") { model.cleanStem(kind, what: "reverb") }
                Button("Remove background noise") { model.cleanStem(kind, what: "noise") }
                Button("Remove crowd") { model.cleanStem(kind, what: "crowd") }
                if AppModel.bleedParts.contains(kind) {
                    Divider()
                    Button("Remove bleed from other instruments") { model.cleanStem(kind, what: "bleed") }
                }
            }
            .disabled(model.cleaning(kind) != nil)
            if kind == .drums || AppModel.drumKinds.contains(kind) {
                Button("Save drums as MIDI…") { model.saveMIDI(model.drumPartsForMIDI(), name: "Drums") }
            } else if kind != .original && kind != .drumsRest {
                Button("Save as MIDI…") { model.saveMIDI([kind], name: kind.title) }
            }
            if model.song(model.openSongID)?.cleanups?[kind.rawValue] != nil {
                Button("Undo clean-up") { model.undoClean(kind) }
            }
        }
    }
}

struct MeterBar: View {
    @Environment(AppModel.self) private var model
    let kind: StemKind
    var body: some View {
        let v = CGFloat(min(1, (model.player.meters[kind] ?? 0) * 1.2))
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.raised)
            RoundedRectangle(cornerRadius: 2).fill(v > 0.95 ? Theme.danger : kind.color).frame(height: 30 * v)
        }
        .frame(width: 6, height: 30)
    }
}

// MARK: transport

struct TransportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Full layout when there is room, compact (no skip buttons / volume slider / labels) when not.
        ViewThatFits(in: .horizontal) {
            content(compact: false)
            content(compact: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.surface)
    }

    @ViewBuilder func content(compact: Bool) -> some View {
        let p = model.player
        @Bindable var player = p
        HStack(spacing: compact ? 8 : 12) {
            HStack(spacing: 8) {
                Button { p.toStart() } label: { Image(systemName: "backward.end.fill") }.buttonStyle(.plain).help("Go to start (Return)")
                if !compact { Button { p.skip(-5) } label: { Image(systemName: "gobackward.5") }.buttonStyle(.plain).help("Back 5 seconds").accessibilityLabel("Back 5 seconds") }
                Button { p.togglePlay() } label: {
                    Image(systemName: p.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold)).frame(width: 44, height: 44)
                        .background(Circle().fill(Theme.accent)).foregroundStyle(Theme.onAccent)
                }.buttonStyle(.plain).help("Play / pause (space)")
                if !compact { Button { p.skip(5) } label: { Image(systemName: "goforward.5") }.buttonStyle(.plain).help("Forward 5 seconds").accessibilityLabel("Forward 5 seconds") }
            }
            .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 1) {
                Text(Theme.timePrecise(p.currentTime)).font(.system(size: 15, weight: .semibold, design: .monospaced))
                Text("/ " + Theme.time(p.duration)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
            }.frame(width: 76, alignment: .leading)

            Divider().frame(height: 30)
            HStack(spacing: 6) {
                Button { if p.practice.loop == nil { p.setLoopA() } else { p.practice.loopOn.toggle() } } label: {
                    HStack(spacing: 4) { Image(systemName: "repeat"); if !compact { Text("Loop") } }
                }.buttonStyle(PillButtonStyle(on: p.practice.loopOn)).fixedSize()
                    .help("Loop (L). Drag on the waveform to pick a range.")
                Button("A") { p.setLoopA() }.buttonStyle(PillButtonStyle()).fixedSize().help("Set loop start here ([)")
                Button("B") { p.setLoopB() }.buttonStyle(PillButtonStyle()).fixedSize().help("Set loop end here (])")
            }
            HStack(spacing: 6) {
                Menu {
                    Picker("Count me in", selection: $player.practice.countInBars) {
                        Text("No count-in").tag(0); Text("1 bar").tag(1); Text("2 bars").tag(2)
                    }.pickerStyle(.inline)
                } label: {
                    Text(p.practice.countInBars == 0 ? "Count-in" : "Count-in: \(p.practice.countInBars)")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Count me in before playback (C cycles)")
                Button { p.practice.clickOn.toggle() } label: {
                    HStack(spacing: 4) { Image(systemName: "metronome.fill"); if !compact { Text("Click") } }
                }
                .buttonStyle(PillButtonStyle(on: p.practice.clickOn)).fixedSize()
                .help("Click that follows the song's beat (K)")
                .disabled(p.analysis == nil)
            }

            Spacer(minLength: 8)
            StepperControl(title: "SPEED", value: "\(Int((p.practice.speed * 100).rounded()))%",
                           minus: { p.stepSpeed(by: -0.05) },
                           plus: { p.stepSpeed(by: 0.05) },
                           reset: { p.practice.speed = 1 }, active: p.practice.speed != 1)
            StepperControl(title: "KEY", value: (p.practice.semitones > 0 ? "+" : "") + "\(p.practice.semitones)" + (p.practice.cents != 0 ? String(format: " %+d¢", p.practice.cents) : ""),
                           minus: { p.practice.semitones = max(-12, p.practice.semitones - 1) },
                           plus: { p.practice.semitones = min(12, p.practice.semitones + 1) },
                           reset: { p.practice.semitones = 0; p.practice.cents = 0 }, active: p.practice.semitones != 0 || p.practice.cents != 0)
            if !compact {
                HStack(spacing: 4) {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.muted)
                    Slider(value: $player.practice.masterVolume, in: 0...1.5).frame(width: 80)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct StepperControl: View {
    let title: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void
    let reset: () -> Void
    var active: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button(action: minus) { Image(systemName: "minus") }.buttonStyle(PillButtonStyle())
                .help("Lower \(title.lowercased())").accessibilityLabel("Lower \(title.lowercased())")
            VStack(spacing: 0) {
                Text(title).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                Text(value).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(active ? Theme.accentText : Theme.text)
            }
            .frame(width: 58)
            .onTapGesture(count: 2, perform: reset)
            .help("Double-click to reset")
            Button(action: plus) { Image(systemName: "plus") }.buttonStyle(PillButtonStyle())
                .help("Raise \(title.lowercased())").accessibilityLabel("Raise \(title.lowercased())")
        }
        .fixedSize()
    }
}
