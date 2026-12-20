import AppKit
import SwiftUI

struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var what = 0            // 0 mix, 1 stems
    @State private var format: ExportFormat = .wav
    @State private var withPractice = true
    @State private var withClick = false
    @State private var onlyLoop = false
    @State private var selected: Set<StemKind> = []
    @State private var busy = false
    @State private var progress = 0.0
    @State private var error: String? = nil

    var body: some View {
        let p = model.player
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.system(size: 22, weight: .bold))
            Picker("", selection: $what) { Text("Your mix").tag(0); Text("Separate parts").tag(1) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            if what == 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Exports what you hear: muted parts stay out, volumes and pan as set.").font(.caption).foregroundStyle(Theme.muted)
                    Toggle("Apply speed (\(Int(p.practice.speed * 100))%) and key (\(p.practice.semitones >= 0 ? "+" : "")\(p.practice.semitones))", isOn: $withPractice)
                    Toggle("Include the click", isOn: $withClick).disabled(p.analysis == nil)
                    Toggle("Only the loop", isOn: $onlyLoop).disabled(p.practice.loop == nil)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Each part as its own file, at the original speed and key.").font(.caption).foregroundStyle(Theme.muted)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                        ForEach(p.tracks) { t in
                            Toggle(t.kind.title, isOn: Binding(get: { selected.contains(t.kind) },
                                                              set: { v in if v { selected.insert(t.kind) } else { selected.remove(t.kind) } }))
                        }
                    }
                }
            }
            Picker("Format", selection: $format) { ForEach(ExportFormat.allCases) { Text($0.title).tag($0) } }.frame(width: 300)
            if busy { ProgressView(value: progress).tint(Theme.accent) }
            if let error { Text(error).font(.caption).foregroundStyle(Theme.danger) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { run() }.buttonStyle(AccentButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(busy || (what == 1 && selected.isEmpty))
            }
        }
        .padding(24).frame(width: 460)
        .background(Theme.surface)
        .onAppear { selected = Set(p.tracks.map(\.kind)) }
    }

    func run() {
        let p = model.player
        guard let id = model.openSongID, let song = model.song(id) else { return }
        error = nil
        if what == 0 {
            guard let url = SaveLocation.ask(title: "Export mix", name: "\(song.title) (Unweave mix).\(format.ext)", types: []) else { return }
            let range: ClosedRange<Double>? = onlyLoop ? p.practice.loop.map { $0.start...$0.end } : nil
            guard let st = p.makeExportState(range: range, includeClick: withClick) else { return }
            let speed = withPractice ? p.practice.speed : 1
            let semis = withPractice ? p.practice.semitones : 0
            let cents = withPractice ? p.practice.cents : 0
            let fmt = format
            busy = true
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try Exporter.renderMix(state: st, speed: speed, semitones: semis, cents: cents, to: url, format: fmt) { v in
                        DispatchQueue.main.async { progress = v }
                    }
                    DispatchQueue.main.async { busy = false; model.showToast("Exported \(url.lastPathComponent)"); SaveLocation.reveal([url]); dismiss() }
                } catch {
                    DispatchQueue.main.async { busy = false; self.error = error.localizedDescription }
                }
            }
        } else {
            guard let folder = SaveLocation.askFolder(prompt: "Export here") else { return }
            let kinds = p.tracks.map(\.kind).filter { selected.contains($0) }
            let fmt = format
            busy = true
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try Exporter.exportStems(songID: id, kinds: kinds, title: song.title, to: folder, format: fmt) { v in
                        DispatchQueue.main.async { progress = v }
                    }
                    DispatchQueue.main.async { busy = false; model.showToast("Exported \(kinds.count) parts"); SaveLocation.reveal([folder]); dismiss() }
                } catch {
                    DispatchQueue.main.async { busy = false; self.error = error.localizedDescription }
                }
            }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var modelsSize: Int64 = 0
    @State private var librarySize: Int64 = 0
    @AppStorage(Appearance.key) private var appearance = Appearance.light.rawValue
    @AppStorage("downloadFormat") private var downloadFormat = ExportFormat.alac.rawValue
    @AppStorage("downloadFolder") private var downloadFolder = ""
    @State private var downloaderVersion = "…"
    @State private var updating = false
    @State private var updateNote: String? = nil

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, new in (Appearance(rawValue: new) ?? .light).apply() }
            }
            Section("Privacy") {
                Label("Everything happens on this Mac. Nothing is uploaded. No account.", systemImage: "lock.shield")
            }
            OutputSettings()
            Section("Storage") {
                LabeledContent("Library", value: ByteCountFormatter.string(fromByteCount: librarySize, countStyle: .file))
                LabeledContent("AI models", value: ByteCountFormatter.string(fromByteCount: modelsSize, countStyle: .file))
                HStack {
                    Button("Show Library in Finder") { NSWorkspace.shared.open(Paths.library) }
                    Button("Show Models in Finder") { NSWorkspace.shared.open(Paths.models) }
                }
            }
            Section("Downloads") {
                LabeledContent("Keep whole saves to") {
                    HStack {
                        Text(downloadFolder.isEmpty ? "Downloads" : (downloadFolder as NSString).lastPathComponent)
                        Button("Choose…") {
                            if let url = SaveLocation.askFolder(prompt: "Save here") { downloadFolder = url.path }
                        }
                    }
                }
                Picker("Format", selection: $downloadFormat) {
                    ForEach(ExportFormat.allCases) { Text($0.title).tag($0.rawValue) }
                }
                LabeledContent("YouTube downloader") {
                    HStack {
                        Text(updating ? "Updating…" : downloaderVersion)
                        Button("Update downloader") {
                            updating = true
                            updateNote = nil
                            Task {
                                do { downloaderVersion = try await EngineClient.updateDownloader(); updateNote = "Up to date." }
                                catch { updateNote = error.localizedDescription }
                                updating = false
                            }
                        }
                        .disabled(updating)
                    }
                }
                if let updateNote {
                    Text(updateNote).font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
            }
            Section("Engine") {
                LabeledContent("Folder", value: Paths.engineDir?.path ?? "not found")
                LabeledContent("Status", value: EngineClient.isConfigured ? "Ready" : "Not set up")
                Button("Set up engine") { model.setup.startBundled() }
                    .disabled(EngineSetup.bundledEngine == nil)
                    .help("Downloads or repairs what Unweave needs to separate songs")
            }
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 600)
        .onAppear {
            DispatchQueue.global().async {
                let m = LibraryStore.folderSize(Paths.models), l = LibraryStore.folderSize(Paths.library)
                DispatchQueue.main.async { modelsSize = m; librarySize = l }
            }
            Task { downloaderVersion = await EngineClient.downloaderVersion() ?? "not installed" }
        }
    }
}

/// Where the player's sound goes: which device, which outputs, and an optional cue feed.
struct OutputSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.player
        let r = p.routing
        let devices = p.devices
        let chosen = r.deviceUID.flatMap { uid in devices.first { $0.uid == uid } }
        let systemOut = AudioDevices.defaultOutput().flatMap { id in devices.first { $0.id == id } }
        let device = chosen ?? systemOut
        let pairs = device?.pairs ?? 1
        let music = min(r.musicPair, pairs - 1)
        let plan = OutputPlan.make(r, devices: devices)
        Section {
            Picker("Play through", selection: Binding(get: { r.deviceUID ?? "" },
                                                      set: { v in p.routing.deviceUID = v.isEmpty ? nil : v })) {
                Text("The Mac's sound output (\(systemOut?.name ?? "default"))").tag("")
                ForEach(devices) { d in Text("\(d.name) · \(d.channels) outputs").tag(d.uid) }
                if let uid = r.deviceUID, chosen == nil { Text("Audio interface not connected").tag(uid) }
            }
            Picker("Music on outputs", selection: Binding(get: { music }, set: { v in
                if v == p.routing.cuePair { p.routing.cuePair = music }  // swap instead of clashing
                p.routing.musicPair = v
            })) {
                ForEach(0..<pairs, id: \.self) { Text(OutputRouting.pairName($0)).tag($0) }
            }
            .disabled(pairs < 2)
            Toggle("Separate cue feed for in-ear monitors or headphones", isOn: Binding(get: { r.cueOn }, set: { on in
                if on && p.routing.cuePair == music { p.routing.cuePair = music == 0 ? 1 : 0 }
                p.routing.cueOn = on
            }))
            .disabled(pairs < 2)
            if r.cueOn && pairs >= 2 {
                Picker("Cue feed on outputs", selection: Binding(get: { r.cuePair }, set: { p.routing.cuePair = $0 })) {
                    ForEach((0..<pairs).filter { $0 != music }, id: \.self) { Text(OutputRouting.pairName($0)).tag($0) }
                }
                Picker("Cue feed plays", selection: Binding(get: { r.cueHasMusic }, set: { p.routing.cueHasMusic = $0 })) {
                    Text("Music, click and count-in").tag(true)
                    Text("Click and count-in only").tag(false)
                }
            }
        } header: {
            Text("Audio output")
        } footer: {
            Text(status(plan: plan, routing: r, pairs: pairs, music: music, device: device))
                .font(.caption).foregroundStyle(Theme.muted)
        }
    }

    private func status(plan: OutputPlan, routing r: OutputRouting, pairs: Int, music: Int, device: OutputDevice?) -> String {
        let name = plan.deviceName.isEmpty ? "the Mac's output" : plan.deviceName
        if plan.fellBack { return "That audio interface isn't connected, so Unweave plays through \(name). It switches back when the interface returns." }
        if pairs < 2 { return "\(name) has 2 outputs, so everything plays on them. To send the click to in-ear monitors only, choose an audio interface with 4 or more outputs." }
        var text = "Music plays on outputs \(OutputRouting.pairName(music)) of \(name)."
        if plan.cue {
            text += " The cue feed on outputs \(OutputRouting.pairName(r.cuePair)) gets the click and count-in"
            text += r.cueHasMusic ? ", plus the music." : " only."
            text += " The music outputs get no click. Right-click a part and choose Cue feed only for parts only the performers should hear, such as a guide vocal."
        } else {
            text += " The click plays with the music."
        }
        return text
    }
}
