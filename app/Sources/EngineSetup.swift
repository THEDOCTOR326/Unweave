import CryptoKit
import Foundation

/// First-launch setup of the engine for a downloaded Unweave. The app carries uv, the engine code, its
/// requirements and setup_engine.sh; this decides when to run that script and prepares what it needs.
enum EngineSetup {
    /// What the installed engine was set up from: the app's version and the bytes of its requirements.
    static func stamp(version: String, files: [URL]) -> String {
        var hash = SHA256()
        for f in files { hash.update(data: (try? Data(contentsOf: f)) ?? Data()) }
        return version + " " + hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Why setup can't start on this Mac, or nil.
    static func blocker(arch: String, freeBytes: Int64) -> String? {
        if arch != "arm64" { return "Unweave needs a Mac with Apple silicon (M1 or later)." }
        if freeBytes < 4_000_000_000 {
            return "Unweave needs about 4 GB of free space to set itself up. Free some space and choose Retry."
        }
        return nil
    }

    /// What the setup screen says went wrong: the tool's own error line beats its last line, which is often just a hint.
    static func failureReason(lastError: String?, lastLine: String, status: Int32) -> String {
        lastError ?? (lastLine.isEmpty ? "Setup stopped (code \(status))." : lastLine)
    }

    static func needed(stampFile: URL, current: String, pythonExists: Bool) -> Bool {
        !pythonExists || (try? String(contentsOf: stampFile, encoding: .utf8)) != current
    }

    /// Copies the app's uv out to the engine folder. A downloaded app's files carry macOS's quarantine
    /// flag; the copy must not, or macOS would refuse to run it on its own.
    static func installUV(from: URL, to: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
        try fm.copyItem(at: from, to: to)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: to.path)
        removexattr(to.path, "com.apple.quarantine", 0)
    }

    /// The engine the app carries (Resources/engine), if this build has one.
    static var bundledEngine: URL? {
        guard let e = Bundle.main.resourceURL?.appendingPathComponent("engine"),
              FileManager.default.fileExists(atPath: e.appendingPathComponent("setup_engine.sh").path) else { return nil }
        return e
    }

    /// The uv the app carries (Contents/Helpers/uv), if this build has one.
    static var bundledUV: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/uv")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u : nil
    }

    /// The stamp for the engine this app carries.
    static func currentStamp(engine: URL) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return stamp(version: version, files: ["requirements.txt", "requirements-nodeps.txt", "setup_engine.sh"]
            .map { engine.appendingPathComponent($0) })
    }

    /// True when this app carries an engine and the installed one isn't set up from it.
    static var neededNow: Bool {
        guard let engine = bundledEngine else { return false }
        return needed(stampFile: Paths.engineStamp, current: currentStamp(engine: engine),
                      pythonExists: FileManager.default.isExecutableFile(atPath: Paths.engineHome.appendingPathComponent(".venv/bin/python").path))
    }
}

/// Runs the app's bundled setup_engine.sh and reports where it is, for the setup screen.
@Observable
final class EngineSetupModel {
    enum Phase: Equatable { case idle, running(step: String, line: String), failed(String), done }
    var phase: Phase = .idle
    var started: Date?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var lastLine = ""
    @ObservationIgnored private var lastError: String?

    var visible: Bool {
        switch phase { case .running, .failed: return true; default: return false }
    }

    init() {
        // A setup still running when the app quits would carry on and could clash with the next launch's.
        NotificationCenter.default.addObserver(forName: NSNotification.Name("NSApplicationWillTerminateNotification"),
                                               object: nil, queue: nil) { [weak self] _ in self?.process?.terminate() }
    }

    /// Puts a failed setup aside, for when the engine from before an update still works (say, offline).
    func later() {
        if case .failed = phase { phase = .idle }
    }

    /// Sets up from the engine and uv this app carries; does nothing when it carries no engine.
    func startBundled() {
        guard let engine = EngineSetup.bundledEngine else { return }
        start(engine: engine, uv: EngineSetup.bundledUV)
    }

    /// `uv` nil: a development build without its own uv, which uses an installed one.
    func start(engine: URL, uv: URL?) {
        if case .running = phase { return }
        started = Date()
        lastLine = ""
        lastError = nil
        var sys = utsname(); uname(&sys)
        let arch = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let free = (try? FileManager.default.homeDirectoryForCurrentUser
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        if let why = EngineSetup.blocker(arch: arch, freeBytes: free) { phase = .failed(why); return }

        var uvPath: String?
        do {
            if let uv { try EngineSetup.installUV(from: uv, to: Paths.engineUV); uvPath = Paths.engineUV.path }
        } catch { phase = .failed("Couldn't prepare the installer: \(error.localizedDescription)"); return }
        uvPath = uvPath ?? ["~/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv"]
            .map { NSString(string: $0).expandingTildeInPath }.first { FileManager.default.isExecutableFile(atPath: $0) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [engine.appendingPathComponent("setup_engine.sh").path]
        var env = ProcessInfo.processInfo.environment
        env["UNWEAVE_ENGINE_SRC"] = engine.path
        env["UNWEAVE_ENGINE_HOME"] = Paths.engineHome.path
        if let uvPath { env["UNWEAVE_UV"] = uvPath }
        let wheels = engine.appendingPathComponent("wheels")
        if FileManager.default.fileExists(atPath: wheels.path) { env["UNWEAVE_WHEELS"] = wheels.path }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        var pending = ""
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            pending += String(decoding: data, as: UTF8.self)
            let lines = pending.components(separatedBy: .newlines)
            pending = lines.last ?? ""
            let done = lines.dropLast().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !done.isEmpty else { return }
            DispatchQueue.main.async { self?.take(done) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            let status = proc.terminationStatus
            DispatchQueue.main.async { self?.finish(status: status, engine: engine) }
        }
        phase = .running(step: "Starting", line: "")
        do { try p.run(); process = p } catch { phase = .failed("Couldn't start setup: \(error.localizedDescription)") }
    }

    private func take(_ lines: [String]) {
        guard case .running(var step, var line) = phase else { return }
        for l in lines {
            if l.hasPrefix("›") { step = String(l.dropFirst()).trimmingCharacters(in: .whitespaces) } else { line = l }
            lastLine = l
            if l.lowercased().hasPrefix("error") { lastError = l }
        }
        phase = .running(step: step, line: line)
    }

    private func finish(status: Int32, engine: URL) {
        process = nil
        if status == 0 {
            // Only after success: an interrupted setup runs again on the next launch and uv picks up where it stopped.
            try? EngineSetup.currentStamp(engine: engine).write(to: Paths.engineStamp, atomically: true, encoding: .utf8)
            phase = .done
        } else {
            phase = .failed(EngineSetup.failureReason(lastError: lastError, lastLine: lastLine, status: status))
        }
    }
}
