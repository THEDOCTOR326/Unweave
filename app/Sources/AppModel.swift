import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case library
    case setlist(UUID)
    case guitar(GuitarSection)
}

/// App-wide state: library, setlists, the job queue, the open song.
@Observable
final class AppModel {
    var songs: [Song] = []
    var setlists: [Setlist] = []
    var sidebar: SidebarItem? = .library

    /// Picks a sidebar row. Library and setlists close the open song; Guitar keeps it loaded,
    /// so "Use <song>" works and the song can play along.
    func select(_ item: SidebarItem?) {
        sidebar = item
        if case .guitar = item { return }
        if openSongID != nil { persistPractice(); player.pause(); openSongID = nil }
    }
    var openSongID: UUID? = nil
    var scalesOpen = false // the player's scales strip
    var search = ""
    var toast: String? = nil
    var separationSheetFor: UUID? = nil
    var exportSheetOpen = false
    var renameFor: UUID? = nil

    // job queue (one engine job at a time)
    private var queue: [Job] = []
    private var running: Job? = nil
    private var client: EngineClient? = nil
    /// Link downloads in progress, so the row's X and Delete can stop them.
    @ObservationIgnored private var linkTasks: [UUID: Task<Void, Never>] = [:]
    private var startedAt: Date? = nil
    var etaText: [UUID: String] = [:]

    let player = PlayerEngine()

    struct Job: Equatable {
        enum Kind: Equatable {
            case separate(reuse: Bool), analyze, lyrics, clean(StemKind, String), midi([StemKind], URL)
            /// Separation and analysis drive the song's status line; lyrics and clean-ups run beside it.
            var drivesSongStatus: Bool {
                switch self { case .separate, .analyze: return true; default: return false }
            }
        }
        let songID: UUID
        let kind: Kind
    }

    init() {
        LibraryStore.ensureFolders()
        songs = LibraryStore.loadSongs()
        setlists = LibraryStore.loadSetlists()
        // Setup first, so jobs left from last time wait for it instead of using a half-installed engine.
        setup.onFinish = { [weak self] in self?.pump() }
        if EngineSetup.neededNow { setup.startBundled() }
        resumeUnfinishedJobs()
    }

    // MARK: songs

    func song(_ id: UUID?) -> Song? { songs.first { $0.id == id } }

    func update(_ id: UUID, save: Bool = true, _ change: (inout Song) -> Void) {
        guard let i = songs.firstIndex(where: { $0.id == id }) else { return }
        change(&songs[i])
        if save { LibraryStore.save(songs[i]) }
    }

    var filteredSongs: [Song] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return songs }
        return songs.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
    }

    func showToast(_ text: String) {
        toast = text
        let current = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.toast == current { self?.toast = nil }
        }
    }

    // MARK: import (F01)

    func importFiles(_ urls: [URL]) {
        let usable = urls.filter { Importer.canImport($0) }
        if usable.count < urls.count { showToast("Some files were skipped: not audio or video.") }
        for url in usable { importFile(url) }
    }

    func importFile(_ url: URL) {
        let title = url.deletingPathExtension().lastPathComponent
        var song = Song(title: title, sourceFilename: url.lastPathComponent)
        song.status = .importing
        song.stage = "Reading the file"
        songs.insert(song, at: 0)
        LibraryStore.save(song)
        let id = song.id
        let access = url.startAccessingSecurityScopedResource()
        Task {
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let duration = try await Importer.decode(url, to: Paths.original(id)) { p in
                    DispatchQueue.main.async { self.update(id, save: false) { $0.progress = p } }
                }
                await MainActor.run {
                    self.update(id) {
                        $0.duration = duration
                        $0.status = .ready
                        $0.stage = nil
                        $0.progress = 0
                    }
                    // Song is playable right away; ask what to pull out.
                    self.separationSheetFor = id
                }
            } catch {
                await MainActor.run {
                    self.update(id) { $0.status = .failed; $0.error = error.localizedDescription; $0.stage = nil }
                }
            }
        }
    }

    /// The "Add a song from a link" sheet, and the link and reason to show when a link didn't work.
    var linkSheetOpen = false
    let setup = EngineSetupModel() // first-launch engine setup of a downloaded app
    var linkRetry: (link: String, problem: String, keepWhole: Bool)? = nil

    /// Downloads a YouTube video's audio or a direct file link, then brings it in like a dropped file.
    /// `keepWhole` saves a copy at once and skips the Separate sheet.
    func importLink(_ url: URL, keepWhole: Bool) {
        let youTube = LinkImport.isYouTube(url)
        let guess = youTube ? "YouTube video" : LinkImport.suggestedTitle(url, response: nil)
        var song = Song(title: guess, sourceFilename: url.lastPathComponent)
        song.status = .importing
        song.stage = youTube ? "Downloading from YouTube" : "Downloading"
        songs.insert(song, at: 0)
        LibraryStore.save(song)
        let id = song.id
        linkTasks[id] = Task {
            defer { DispatchQueue.main.async { self.linkTasks[id] = nil } }
            var downloaded: URL? = nil
            do {
                let report: @Sendable (Double) -> Void = { p in
                    DispatchQueue.main.async { self.update(id, save: false) { $0.progress = p } }
                }
                let (file, title) = youTube
                    ? try await LinkImport.fetchYouTube(url, into: Paths.songDir(id), progress: report)
                    : try await LinkImport.download(url, into: Paths.songDir(id), progress: report)
                downloaded = file
                await MainActor.run {
                    self.update(id) { $0.title = title; $0.sourceFilename = "\(title).\(file.pathExtension)"; $0.stage = "Reading the file"; $0.progress = 0 }
                }
                let duration = try await Importer.decode(file, to: Paths.original(id)) { p in
                    DispatchQueue.main.async { self.update(id, save: false) { $0.progress = p } }
                }
                try? FileManager.default.removeItem(at: file)
                try Task.checkCancellation()  // stopped while reading the file: don't add it or save a copy
                await MainActor.run {
                    self.update(id) { $0.duration = duration; $0.status = .ready; $0.stage = nil; $0.progress = 0 }
                    if !keepWhole { self.separationSheetFor = id }
                }
                if keepWhole { await saveDownloadCopy(id, title: title) }
            } catch {
                if let downloaded { try? FileManager.default.removeItem(at: downloaded) }
                await MainActor.run {
                    // nothing usable came in: drop the placeholder and reopen the sheet with the reason
                    self.songs.removeAll { $0.id == id }
                    try? FileManager.default.removeItem(at: Paths.songDir(id))
                    if !(error is CancellationError) {
                        self.linkRetry = (url.absoluteString, error.localizedDescription, keepWhole)
                        self.linkSheetOpen = true
                    }
                }
            }
        }
    }

    /// Keep whole: a copy of the song as it came in, in the Downloads folder and format.
    /// A failed save leaves the song in the library and says why.
    private func saveDownloadCopy(_ id: UUID, title: String) async {
        let folder = DownloadSettings.folder
        do {
            let saved = try Exporter.saveCopy(of: Paths.original(id), title: title, format: DownloadSettings.format, in: folder)
            await MainActor.run {
                showToast("Saved “\(saved.lastPathComponent)” to \(folder.lastPathComponent)")
                SaveLocation.reveal([saved])
            }
        } catch {
            await MainActor.run { showToast("The song is in your library, but saving a copy failed: \(error.localizedDescription)") }
        }
    }

    func delete(_ id: UUID) {
        guard let s = song(id) else { return }
        cancelJobs(for: id)
        if openSongID == id { player.unload(); openSongID = nil }
        LibraryStore.delete(s)
        songs.removeAll { $0.id == id }
        for i in setlists.indices { setlists[i].songIDs.removeAll { $0 == id } }
        LibraryStore.saveSetlists(setlists)
        showToast("Moved “\(s.title)” to the Trash.")
    }

    func open(_ id: UUID) {
        guard let s = song(id) else { return }
        openSongID = id
        player.load(song: s)
    }

    // MARK: separation (F01)

    func startSeparation(_ id: UUID, stems: [StemKind], quality: SeparationQuality) {
        let alreadyHas = !(song(id)?.separation.leaves.isEmpty ?? true)
        update(id) {
            $0.separation.requested = stems
            $0.separation.quality = quality
            $0.status = .queued
            $0.stage = "Waiting to start"
            $0.progress = 0
            $0.error = nil
        }
        enqueue(Job(songID: id, kind: .separate(reuse: alreadyHas)))
        enqueue(Job(songID: id, kind: .analyze))
    }

    /// Re-runs beat, key, chord and section detection on the existing parts (no re-separation).
    func reanalyze(_ id: UUID) {
        guard let s = song(id), !s.separation.leaves.isEmpty || FileManager.default.fileExists(atPath: Paths.original(id).path) else { return }
        update(id) { $0.status = .queued; $0.stage = "Waiting to start"; $0.progress = 0; $0.error = nil }
        enqueue(Job(songID: id, kind: .analyze))
    }

    func transcribeLyrics(_ id: UUID) {
        update(id) { $0.lyricsStatus = "running" }
        enqueue(Job(songID: id, kind: .lyrics))
    }

    private func enqueue(_ job: Job) {
        if queue.contains(job) || running == job { return }
        queue.append(job)
        pump()
    }

    func cancelJobs(for id: UUID) {
        linkTasks.removeValue(forKey: id)?.cancel()
        queue.removeAll { $0.songID == id }
        if running?.songID == id { client?.cancel() }
        update(id) {
            if $0.status.isBusy { $0.status = .cancelled; $0.stage = nil }
            if $0.lyricsStatus == "running" { $0.lyricsStatus = nil }
        }
    }

    func retry(_ id: UUID) {
        guard let s = song(id) else { return }
        if !FileManager.default.fileExists(atPath: Paths.original(id).path) {
            showToast("The original file is missing. Import it again.")
            return
        }
        let stems = s.separation.requested.isEmpty ? SeparationPreset.all[1].stems : s.separation.requested
        startSeparation(id, stems: stems, quality: s.separation.quality)
    }

    /// Fix #2: jobs that were running when the app quit are picked up again.
    private func resumeUnfinishedJobs() {
        for s in songs {
            switch s.status {
            case .queued, .separating:
                enqueue(Job(songID: s.id, kind: .separate(reuse: true)))
                enqueue(Job(songID: s.id, kind: .analyze))
            case .analyzing:
                enqueue(Job(songID: s.id, kind: .analyze))
            case .importing:
                update(s.id) { $0.status = .failed; $0.error = "The import was interrupted. Drop the file in again." }
            default: break
            }
            if s.lyricsStatus == "running" { enqueue(Job(songID: s.id, kind: .lyrics)) }
        }
    }

    private func pump() {
        guard running == nil, !queue.isEmpty, !setup.visible else { return }
        let job = queue.removeFirst()
        guard let s = song(job.songID) else { pump(); return }
        running = job
        let client = EngineClient()
        self.client = client
        startedAt = Date()
        let id = s.id
        var args: [String]
        switch job.kind {
        case .separate(let reuse):
            update(id) { $0.status = .separating; $0.stage = "Starting"; $0.progress = 0 }
            args = ["separate", "--input", Paths.original(id).path, "--out", Paths.stemsDir(id).path,
                    "--stems", s.separation.requested.map(\.rawValue).joined(separator: ","),
                    "--quality", s.separation.quality.rawValue, "--models", Paths.models.path]
            if reuse { args.append("--reuse") }
        case .analyze:
            update(id) { $0.status = .analyzing; $0.stage = "Listening for the beat"; $0.progress = 0 }
            args = ["analyze", "--input", Paths.original(id).path, "--stems", Paths.stemsDir(id).path,
                    "--out", Paths.analysis(id).path]
        case .clean(let kind, let what):
            cleanProgress = 0
            args = ["clean", "--input", Paths.stem(id, kind).path, "--what", what, "--part", kind.rawValue,
                    "--out", Paths.cleaningTemp(id, kind).path, "--models", Paths.models.path]
        case .midi(let kinds, _):
            cleanProgress = 0
            args = ["midi", "--out", Paths.midiTemp(id).path, "--models", Paths.models.path]
            for k in kinds { args += ["--input", "\(k.rawValue)=\(Paths.stem(id, k).path)"] }
            if let bpm = LibraryStore.loadAnalysis(id)?.bpm, bpm > 0 { args += ["--bpm", String(format: "%.3f", bpm)] }
        case .lyrics:
            let vocalKinds: [StemKind] = [.vocals, .leadVocals]
            let src = vocalKinds.map { Paths.stem(id, $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
                ?? Paths.original(id)
            args = ["lyrics", "--input", src.path, "--out", Paths.lyrics(id).path]
        }

        var stageIndex = 1, stageTotal = 1
        Task {
            do {
                _ = try await client.run(args) { [weak self] ev in
                    guard let self else { return }
                    switch ev {
                    case .stage(_, let label, let index, let total):
                        stageIndex = index; stageTotal = total
                        if job.kind.drivesSongStatus {
                            self.update(id, save: false) { $0.stage = label; $0.progress = Double(index - 1) / Double(max(1, total)) }
                        }
                    case .progress(let f) where !job.kind.drivesSongStatus:
                        if case .clean = job.kind { self.cleanProgress = f }
                        if case .midi = job.kind { self.cleanProgress = f }
                    case .progress(let f):
                        if job.kind.drivesSongStatus {
                            let overall = (Double(stageIndex - 1) + f) / Double(max(1, stageTotal))
                            self.update(id, save: false) { $0.progress = overall }
                            self.updateETA(id, overall)
                        }
                    case .stem(let kind):
                        if let k = StemKind(rawValue: kind) {
                            self.update(id, save: false) {
                                if !$0.separation.leaves.contains(k) { $0.separation.leaves.append(k) }
                            }
                        }
                    case .error(let m): NSLog("Unweave engine error: \(m)")
                    case .log(let m): NSLog("engine: \(m)")
                    case .done: break
                    }
                }
                await MainActor.run { self.finish(job, error: nil) }
            } catch is CancellationError {
                await MainActor.run { self.finish(job, error: nil, cancelled: true) }
            } catch {
                await MainActor.run { self.finish(job, error: error) }
            }
        }
    }

    private func updateETA(_ id: UUID, _ fraction: Double) {
        guard let start = startedAt, fraction > 0.04 else { etaText[id] = nil; return }
        let elapsed = Date().timeIntervalSince(start)
        let remaining = elapsed / fraction * (1 - fraction)
        etaText[id] = remaining < 60 ? "under a minute left" : "\(Int((remaining / 60).rounded(.up))) min left"
    }

    private func finish(_ job: Job, error: Error?, cancelled: Bool = false) {
        let id = job.songID
        running = nil
        client = nil
        etaText[id] = nil
        if case .midi = job.kind, error != nil || cancelled {
            try? FileManager.default.removeItem(at: Paths.midiTemp(id))
            if let error, !cancelled {
                NSLog("Unweave MIDI failed: \(error.localizedDescription)")
                showToast("Couldn't write the MIDI file.")
            }
        } else if case .clean(let kind, _) = job.kind, error != nil || cancelled {
            try? FileManager.default.removeItem(at: Paths.cleaningTemp(id, kind))
            if let error, !cancelled {
                NSLog("Unweave clean-up failed: \(error.localizedDescription)")
                showToast("Couldn't clean up \(kind.title.lowercased()). The part is unchanged.")
            }
        } else if cancelled {
            update(id) { s in
                if job.kind == .lyrics { s.lyricsStatus = nil } else { s.status = .cancelled; s.stage = nil }
            }
        } else if let error {
            queue.removeAll { $0.songID == id && $0.kind.drivesSongStatus }
            update(id) { s in
                if job.kind == .lyrics { s.lyricsStatus = "failed" } else {
                    s.status = .failed; s.error = error.localizedDescription; s.stage = nil
                }
            }
            showToast(job.kind == .lyrics ? "Couldn't transcribe the lyrics." : "Couldn't split this one.")
        } else {
            switch job.kind {
            case .separate:
                update(id) { s in
                    s.separation.leaves = LibraryStore.availableStems(s)
                    if !self.queue.contains(Job(songID: id, kind: .analyze)) { s.status = .ready }
                }
            case .analyze:
                // edits are stored by position; a fresh analysis has new positions
                update(id) { $0.status = .ready; $0.stage = nil; $0.progress = 1; $0.chordEdits = [:]; $0.sectionEdits = [:] }
                if let s = song(id) { showToast("“\(s.title)” is ready. Every part is yours.") }
            case .lyrics:
                update(id) { $0.lyricsStatus = "done" }
            case .midi(_, let dest):
                let fm = FileManager.default
                do {
                    if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                    try fm.moveItem(at: Paths.midiTemp(id), to: dest)
                    showToast("Saved \(dest.lastPathComponent).")
                } catch {
                    try? fm.removeItem(at: Paths.midiTemp(id))
                    showToast("Couldn't save the MIDI file: \(error.localizedDescription)")
                }
            case .clean(let kind, let what):
                if applyCleanedFile(id, kind) {
                    update(id) { s in
                        var c = s.cleanups ?? [:]
                        c[kind.rawValue, default: []].append(what)
                        s.cleanups = c
                    }
                    if openSongID == id, let s = song(id) { player.reloadAudio(song: s) }
                    showToast("\(kind.title) cleaned up. Right-click it to undo.")
                }
            }
            if openSongID == id, let s = song(id) { player.reloadIfNeeded(song: s) }
        }
        pump()
    }

    // MARK: chord chart

    /// Saves the open song's chord chart or full report in the current key and chord style (no capo from the menu).
    @MainActor func exportChordChart(_ settings: GuitarSettings) {
        guard let a = player.analysis else { return }
        var chords = a.chords
        if let s = song(openSongID) {
            for (k, v) in s.chordEdits {
                if let i = Int(k), i < chords.count, let parsed = ChordTheory.parse(v) {
                    chords[i].root = parsed.root; chords[i].quality = parsed.quality; chords[i].label = v
                }
            }
        }
        let level = ChordLevel(rawValue: UserDefaults.standard.string(forKey: "chordLevel") ?? "") ?? .basic
        let flats = ChordTheory.useFlats(keyRoot: a.key.root, mode: a.key.mode, transpose: player.practice.semitones)
        ChordChart.save(title: player.title, analysis: a, chords: chords,
                        options: .init(transpose: player.practice.semitones, capo: 0, level: level, flats: flats),
                        settings: settings, model: self)
    }

    // MARK: part clean-up

    /// 0…1 progress of the clean-up that is running, for the part's row.
    var cleanProgress: Double = 0

    /// The clean-up running or waiting for this part of the open song, if any.
    func cleaning(_ kind: StemKind) -> String? {
        guard let id = openSongID else { return nil }
        for j in [running].compactMap({ $0 }) + queue where j.songID == id {
            if case .clean(let k, let what) = j.kind, k == kind { return what }
        }
        return nil
    }

    func isCleaningNow(_ kind: StemKind) -> Bool {
        guard let j = running, j.songID == openSongID, case .clean(let k, _) = j.kind else { return false }
        return k == kind
    }

    /// Whether this part of the open song is being written out as MIDI (running or waiting).
    func writingMIDI(_ kind: StemKind) -> (running: Bool, waiting: Bool) {
        guard let id = openSongID else { return (false, false) }
        if let j = running, j.songID == id, case .midi(let ks, _) = j.kind, ks.contains(kind) { return (true, false) }
        let waiting = queue.contains { j in
            if j.songID == id, case .midi(let ks, _) = j.kind { return ks.contains(kind) }
            return false
        }
        return (false, waiting)
    }

    // MARK: MIDI

    static let drumKinds: [StemKind] = [.kick, .snare, .toms, .hihat, .cymbals]

    /// The parts to send for a "drums as MIDI" file: the split kit if the song has it, else the drums part.
    func drumPartsForMIDI() -> [StemKind] {
        let have = player.tracks.map(\.kind)
        let kit = Self.drumKinds.filter(have.contains)
        return kit.isEmpty ? (have.contains(.drums) ? [.drums] : []) : kit
    }

    /// Asks where to save, then writes the notes of `kinds` into one MIDI file.
    @MainActor func saveMIDI(_ kinds: [StemKind], name: String) {
        guard let id = openSongID, let s = song(id), s.status == .ready, !kinds.isEmpty else { return }
        guard let url = SaveLocation.ask(
            title: "Save as MIDI", name: "\(s.title) - \(name).mid", types: [.midi],
            message: "Notes are detected from the recording, so check them by ear. The file uses the song's tempo."
        ) else { return }
        enqueue(Job(songID: id, kind: .midi(kinds, url)))
        showToast("Writing out the notes…")
    }

    /// Parts with a model made for that instrument, which can take out what leaked in from the others.
    static let bleedParts: Set<StemKind> = [.vocals, .leadVocals, .backingVocals, .maleVocals, .femaleVocals,
                                            .bass, .drums, .guitar, .piano, .winds, .kick, .snare, .toms, .hihat, .cymbals]

    /// Takes reverb, noise, crowd or bleed out of one part of the open song.
    func cleanStem(_ kind: StemKind, what: String) {
        guard let id = openSongID, song(id)?.status == .ready, cleaning(kind) == nil else { return }
        enqueue(Job(songID: id, kind: .clean(kind, what)))
    }

    /// Puts the part back as it was separated.
    func undoClean(_ kind: StemKind) {
        guard let id = openSongID, cleaning(kind) == nil else { return }
        let fm = FileManager.default
        let backup = Paths.untouchedStem(id, kind), live = Paths.stem(id, kind)
        guard fm.fileExists(atPath: backup.path) else { return }
        do {
            _ = try fm.replaceItemAt(live, withItemAt: backup)
        } catch {
            showToast("Couldn't undo: \(error.localizedDescription)"); return
        }
        update(id) { s in s.cleanups?[kind.rawValue] = nil }
        if let s = song(id) { player.reloadAudio(song: s) }
        showToast("\(kind.title) is back as it was separated.")
    }

    /// Swaps the engine's cleaned file in, keeping the untouched part the first time.
    private func applyCleanedFile(_ id: UUID, _ kind: StemKind) -> Bool {
        let fm = FileManager.default
        let temp = Paths.cleaningTemp(id, kind), live = Paths.stem(id, kind), backup = Paths.untouchedStem(id, kind)
        guard fm.fileExists(atPath: temp.path) else { return false }
        do {
            if !fm.fileExists(atPath: backup.path) { try fm.copyItem(at: live, to: backup) }
            _ = try fm.replaceItemAt(live, withItemAt: temp)
            return true
        } catch {
            try? fm.removeItem(at: temp)
            showToast("Couldn't save the cleaned part: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: markers

    var openMarkers: [Marker] { song(openSongID)?.markers ?? [] }

    /// Drops a marker at the playhead (or a given time), named "Marker n".
    func addMarker(at t: Double? = nil) {
        guard let id = openSongID else { return }
        let time = max(0, t ?? player.currentTime)
        // one marker per spot: tapping M twice in the same place doesn't stack them
        if openMarkers.contains(where: { abs($0.time - time) < 0.25 }) { return }
        let n = (song(id)?.markers.count ?? 0) + 1
        update(id) { s in
            s.markers.append(Marker(time: time, label: "Marker \(n)"))
            s.markers.sort { $0.time < $1.time }
        }
    }

    func renameMarker(_ markerID: UUID, to name: String) {
        guard let id = openSongID else { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !clean.isEmpty else { return }
        update(id) { s in
            if let i = s.markers.firstIndex(where: { $0.id == markerID }) { s.markers[i].label = clean }
        }
    }

    func deleteMarker(_ markerID: UUID) {
        guard let id = openSongID else { return }
        update(id) { $0.markers.removeAll { $0.id == markerID } }
    }

    /// Jumps to the next / previous marker from the playhead.
    func jumpMarker(forward: Bool) {
        let t = player.currentTime
        let target = forward ? openMarkers.first { $0.time > t + 0.3 } : openMarkers.last { $0.time < t - 0.3 }
        if let m = target { player.seek(to: m.time) }
    }

    // MARK: sections

    /// Renames a detected section; an empty name puts the detected one back.
    func renameSection(_ index: Int, to name: String) {
        guard let id = openSongID else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { s in
            if clean.isEmpty { s.sectionEdits.removeValue(forKey: String(index)) } else { s.sectionEdits[String(index)] = String(clean.prefix(40)) }
        }
        if let s = song(id) { player.applySectionEdits(s.sectionEdits) }
    }

    // MARK: setlists (F06)

    func addSetlist(named name: String) -> UUID {
        let s = Setlist(name: name)
        setlists.append(s)
        LibraryStore.saveSetlists(setlists)
        return s.id
    }

    func updateSetlist(_ id: UUID, _ change: (inout Setlist) -> Void) {
        guard let i = setlists.firstIndex(where: { $0.id == id }) else { return }
        change(&setlists[i])
        LibraryStore.saveSetlists(setlists)
    }

    func deleteSetlist(_ id: UUID) {
        setlists.removeAll { $0.id == id }
        LibraryStore.saveSetlists(setlists)
        if sidebar == .setlist(id) { sidebar = .library }
    }

    // MARK: persistence of player state

    func persistPractice() {
        guard let id = openSongID else { return }
        update(id) { s in
            s.practice = player.practice
            s.mix = player.mixState
        }
    }
}
