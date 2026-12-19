import Foundation

/// File-based library: one folder per song (song.json, original.wav, stems/, analysis.json, lyrics.json).
enum Paths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Unweave", isDirectory: true)
    }
    static var library: URL { root.appendingPathComponent("Library", isDirectory: true) }
    static var models: URL { root.appendingPathComponent("Models", isDirectory: true) }
    static var setlists: URL { root.appendingPathComponent("setlists.json") }

    static func songDir(_ id: UUID) -> URL { library.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func songJSON(_ id: UUID) -> URL { songDir(id).appendingPathComponent("song.json") }
    static func original(_ id: UUID) -> URL { songDir(id).appendingPathComponent("original.wav") }
    static func stemsDir(_ id: UUID) -> URL { songDir(id).appendingPathComponent("stems", isDirectory: true) }
    static func stem(_ id: UUID, _ kind: StemKind) -> URL {
        kind == .original ? original(id) : stemsDir(id).appendingPathComponent("\(kind.rawValue).wav")
    }
    static func analysis(_ id: UUID) -> URL { songDir(id).appendingPathComponent("analysis.json") }
    static func lyrics(_ id: UUID) -> URL { songDir(id).appendingPathComponent("lyrics.json") }
    /// The part as separated, kept the first time it is cleaned up so the clean-up can be undone.
    static func untouchedStem(_ id: UUID, _ kind: StemKind) -> URL { stemsDir(id).appendingPathComponent("\(kind.rawValue).untouched.wav") }
    static func cleaningTemp(_ id: UUID, _ kind: StemKind) -> URL { stemsDir(id).appendingPathComponent("\(kind.rawValue).cleaning.wav") }
    static func midiTemp(_ id: UUID) -> URL { songDir(id).appendingPathComponent("notes.mid") }
    static func manifest(_ id: UUID) -> URL { stemsDir(id).appendingPathComponent("manifest.json") }

    /// Where the engine lives at run time: its code (stemengine/) and Python environment (.venv/).
    /// Kept under Application Support so running it never touches privacy-protected folders
    /// such as Documents, which would make macOS ask for access after every rebuild.
    static var engineHome: URL { root.appendingPathComponent("Engine", isDirectory: true) }
    /// What the installed engine was set up from (see EngineSetup.stamp); written only after setup succeeds.
    static var engineStamp: URL { engineHome.appendingPathComponent("installed.txt") }
    /// The app's own uv, copied out of the bundle by first-launch setup.
    static var engineUV: URL { engineHome.appendingPathComponent("bin/uv") }

    /// The engine folder: env var (development) > Info.plist > Application Support > bundled copy.
    static var engineDir: URL? {
        if let env = ProcessInfo.processInfo.environment["UNWEAVE_ENGINE_DIR"] { return URL(fileURLWithPath: env) }
        if let s = Bundle.main.object(forInfoDictionaryKey: "UnweaveEngineDir") as? String, !s.isEmpty {
            return URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
        }
        if FileManager.default.fileExists(atPath: engineHome.appendingPathComponent("stemengine").path) { return engineHome }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("engine"),
           FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        return nil
    }
}

enum JSONIO {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic) // temp file + rename: never half-written
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    /// For a file the app rewrites as a whole (settings, setlists): if it's there but can't be read, it is moved to
    /// "<name>.unreadable" first, so starting fresh never saves over it.
    static func readOrSetAside<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do { return try decoder.decode(type, from: data) } catch {
            let aside = SaveLocation.unique(url.appendingPathExtension("unreadable"))
            NSLog("Unweave: \(url.lastPathComponent) couldn't be read (\(error)); moved it to \(aside.lastPathComponent)")
            try? FileManager.default.moveItem(at: url, to: aside)
            return nil
        }
    }
}

enum LibraryStore {
    static func ensureFolders() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Paths.library, withIntermediateDirectories: true)
        try? fm.createDirectory(at: Paths.models, withIntermediateDirectories: true)
    }

    static func loadSongs() -> [Song] {
        ensureFolders()
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Paths.library, includingPropertiesForKeys: nil)) ?? []
        var songs: [Song] = []
        for dir in dirs where dir.hasDirectoryPath {
            let file = dir.appendingPathComponent("song.json")
            guard let data = try? Data(contentsOf: file) else { continue }
            do { songs.append(try JSONIO.decoder.decode(Song.self, from: data)) } catch {
                // e.g. a new required field in Song: say which file, never drop a song silently
                NSLog("Unweave: couldn't read \(file.path): \(error)")
            }
        }
        return songs.sorted { $0.importedAt > $1.importedAt }
    }

    static func save(_ song: Song) {
        do { try JSONIO.write(song, to: Paths.songJSON(song.id)) } catch {
            NSLog("Unweave: could not save song \(song.id): \(error)")
        }
    }

    static func delete(_ song: Song) {
        try? FileManager.default.trashItem(at: Paths.songDir(song.id), resultingItemURL: nil)
    }

    static func loadAnalysis(_ id: UUID) -> Analysis? { JSONIO.read(Analysis.self, from: Paths.analysis(id)) }
    static func loadLyrics(_ id: UUID) -> Lyrics? { JSONIO.read(Lyrics.self, from: Paths.lyrics(id)) }
    static func saveLyrics(_ lyrics: Lyrics, _ id: UUID) { try? JSONIO.write(lyrics, to: Paths.lyrics(id)) }
    static func loadManifest(_ id: UUID) -> StemManifest? { JSONIO.read(StemManifest.self, from: Paths.manifest(id)) }

    /// Leaves that exist on disk, in mixer order.
    static func availableStems(_ song: Song) -> [StemKind] {
        let fm = FileManager.default
        let leaves: [StemKind]
        if let m = loadManifest(song.id) {
            leaves = m.leaves.compactMap { StemKind(rawValue: $0) }
        } else {
            leaves = song.separation.leaves
        }
        return leaves.filter { fm.fileExists(atPath: Paths.stem(song.id, $0).path) }.sorted { $0.sortIndex < $1.sortIndex }
    }

    static func loadSetlists() -> [Setlist] { JSONIO.readOrSetAside([Setlist].self, from: Paths.setlists) ?? [] }
    static func saveSetlists(_ s: [Setlist]) { try? JSONIO.write(s, to: Paths.setlists) }

    static func folderSize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
