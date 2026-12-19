import Foundation

/// Runs `python -m stemengine <command>` and streams its JSON-lines events.
final class EngineClient {
    enum Event {
        case stage(id: String, label: String, index: Int, total: Int)
        case progress(Double)
        case stem(String)
        case log(String)
        case error(String)
        case done([String: Any])
    }

    private var process: Process?
    private(set) var cancelled = false

    static var isConfigured: Bool { python != nil }
    static let notSetUp = "The engine isn't set up yet. Choose Unweave › Set Up Engine…"

    /// The YouTube downloader's version inside the engine, or nil if it isn't installed.
    static func downloaderVersion() async -> String? {
        guard let python else { return nil }
        return try? await runTool(python, ["-c", "import yt_dlp; print(yt_dlp.version.__version__)"])
            .split(separator: "\n").last.map(String.init)
    }

    /// Upgrades the YouTube downloader and its helper inside the engine; returns the version now installed.
    static func updateDownloader() async throws -> String {
        guard let python else {
            throw NSError(domain: "Unweave", code: 1, userInfo: [NSLocalizedDescriptionKey: EngineClient.notSetUp])
        }
        let uv = [Paths.engineUV.path, "~/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv"]
            .map { NSString(string: $0).expandingTildeInPath }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv else {
            throw NSError(domain: "Unweave", code: 1, userInfo: [NSLocalizedDescriptionKey: EngineClient.notSetUp])
        }
        _ = try await runTool(URL(fileURLWithPath: uv), ["pip", "install", "--python", python.path, "-U", "yt-dlp", "yt-dlp-ejs"],
                              env: EngineSetup.uvEnvironment(base: ProcessInfo.processInfo.environment, home: Paths.engineHome))
        return await downloaderVersion() ?? "unknown"
    }

    /// Runs a program to the end off the main thread; returns its output, or throws with the end of it.
    private static func runTool(_ exe: URL, _ args: [String], env: [String: String]? = nil) async throws -> String {
        try await Task.detached {
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            if let env { p.environment = env }
            let out = Pipe()
            p.standardOutput = out
            p.standardError = out  // one pipe: reading two in turn can stall when the second fills up
            try p.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            p.waitUntilExit()
            guard p.terminationStatus == 0 else {
                throw NSError(domain: "Unweave", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(text.suffix(400))])
            }
            return text
        }.value
    }

    static var python: URL? {
        guard let dir = Paths.engineDir else { return nil }
        let py = dir.appendingPathComponent(".venv/bin/python")
        return FileManager.default.isExecutableFile(atPath: py.path) ? py : nil
    }

    /// Runs to completion. Calls `onEvent` on the main queue. Returns the final "done" payload or throws.
    func run(_ args: [String], onEvent: @escaping (Event) -> Void) async throws -> [String: Any] {
        guard let python = EngineClient.python, let dir = Paths.engineDir else {
            throw NSError(domain: "Unweave", code: 1, userInfo: [NSLocalizedDescriptionKey: EngineClient.notSetUp])
        }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-m", "stemengine"] + args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
        env["TOKENIZERS_PARALLELISM"] = "false"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        process = p

        let tail = StderrTail()
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if let s = String(data: d, encoding: .utf8), !s.isEmpty { tail.append(s) }
        }

        // Cancelling the calling Task (the row's X, Delete) stops the engine.
        return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { cont in
            var buffer = Data()
            var donePayload: [String: Any]? = nil
            var errorMessage: String? = nil
            let lock = NSLock()

            func handle(line: Data) {
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let ev = obj["event"] as? String else { return }
                let event: Event?
                switch ev {
                case "stage":
                    event = .stage(id: obj["id"] as? String ?? "", label: obj["label"] as? String ?? "",
                                   index: obj["index"] as? Int ?? 1, total: obj["total"] as? Int ?? 1)
                case "progress": event = .progress(obj["fraction"] as? Double ?? 0)
                case "stem": event = .stem(obj["kind"] as? String ?? "")
                case "log": event = .log(obj["message"] as? String ?? "")
                case "error":
                    let m = obj["message"] as? String ?? "Unknown error"
                    lock.lock(); errorMessage = m; lock.unlock()
                    event = .error(m)
                case "done":
                    lock.lock(); donePayload = obj; lock.unlock()
                    event = .done(obj)
                default: event = nil
                }
                if let event { DispatchQueue.main.async { onEvent(event) } }
            }

            let bufferLock = NSLock()
            out.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if d.isEmpty { return }
                bufferLock.lock()
                buffer.append(d)
                var lines: [Data] = []
                while let nl = buffer.firstIndex(of: 0x0A) {
                    lines.append(buffer.subdata(in: buffer.startIndex..<nl))
                    buffer.removeSubrange(buffer.startIndex...nl)
                }
                bufferLock.unlock()
                lines.forEach(handle(line:))
            }

            p.terminationHandler = { [weak self] proc in
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                // drain anything left
                let rest = out.fileHandleForReading.readDataToEndOfFile()
                bufferLock.lock()
                buffer.append(rest)
                let leftover = buffer.split(separator: 0x0A).map { Data($0) }
                buffer.removeAll()
                bufferLock.unlock()
                leftover.forEach(handle(line:))
                lock.lock(); let done = donePayload; let em = errorMessage; lock.unlock()
                if self?.cancelled == true {
                    cont.resume(throwing: CancellationError())
                } else if proc.terminationStatus == 0, let done {
                    cont.resume(returning: done)
                } else {
                    let msg = em ?? "The engine stopped unexpectedly (code \(proc.terminationStatus)).\n\(tail.text.suffix(800))"
                    cont.resume(throwing: NSError(domain: "Unweave", code: Int(proc.terminationStatus),
                                                  userInfo: [NSLocalizedDescriptionKey: msg]))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error); return }
            if cancelled { p.interrupt() }  // cancelled while it was starting
        } } onCancel: { self.cancel() }
    }

    func cancel() {
        cancelled = true
        if process?.isRunning == true { process?.interrupt() }  // interrupt() on a process not yet started raises
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.process?.isRunning == true { self?.process?.terminate() }
        }
    }
}

/// Thread-safe tail of the engine's stderr, for error messages.
final class StderrTail: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func append(_ s: String) { lock.lock(); value = String((value + s).suffix(4000)); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return value }
}
