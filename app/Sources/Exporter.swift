import AVFoundation
import Foundation

enum ExportFormat: String, CaseIterable, Identifiable {
    case wav, aiff, m4a, alac, flac, mp3
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wav: return "WAV (24-bit)"
        case .aiff: return "AIFF (24-bit)"
        case .m4a: return "M4A (AAC 256 kbps)"
        case .alac: return "Apple Lossless"
        case .flac: return "FLAC"
        case .mp3: return "MP3 (320 kbps)"
        }
    }
    var ext: String {
        switch self {
        case .wav: return "wav"
        case .aiff: return "aif"
        case .m4a, .alac: return "m4a"
        case .flac: return "flac"
        case .mp3: return "mp3"
        }
    }
    var settings: [String: Any] {
        switch self {
        case .wav, .mp3:  // MP3 is rendered to WAV first, then encoded by the engine
            return [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        case .aiff:
            return [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: true]
        case .m4a:
            return [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 256_000]
        case .alac:
            return [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVEncoderBitDepthHintKey: 24]
        case .flac:
            return [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVEncoderBitDepthHintKey: 24]
        }
    }
}

enum Exporter {
    /// macOS has no MP3 encoder, so the engine encodes MP3 with LAME. Blocks until done.
    static func encodeMP3(from wav: URL, to dest: URL, title: String) throws {
        guard let python = EngineClient.python, let dir = Paths.engineDir else {
            throw NSError(domain: "Unweave", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "MP3 export needs the engine. Choose Unweave › Set Up Engine…, or pick another format."])
        }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-m", "stemengine", "encode", "--input", wav.path, "--out", dest.path, "--title", title]
        p.currentDirectoryURL = dir
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var problem: String? = nil
        for line in data.split(separator: UInt8(ascii: "\n")) {
            if let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
               obj["event"] as? String == "error" { problem = obj["message"] as? String ?? "MP3 encoding failed." }
        }
        if p.terminationStatus != 0 || problem != nil || !FileManager.default.fileExists(atPath: dest.path) {
            throw NSError(domain: "Unweave", code: 3, userInfo: [NSLocalizedDescriptionKey: problem ?? "MP3 encoding failed."])
        }
    }

    /// Renders the current mix (mute/solo/volume/pan, speed, key, optional click) offline to a file.
    static func renderMix(state: RenderState, speed: Double, semitones: Int, cents: Int,
                          to url: URL, format: ExportFormat, progress: @escaping (Double) -> Void) throws {
        if format == .mp3 {
            let wav = FileManager.default.temporaryDirectory.appendingPathComponent("unweave-mix-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: wav) }
            try renderMix(state: state, speed: speed, semitones: semitones, cents: cents, to: wav, format: .wav) { progress($0 * 0.9) }
            try encodeMP3(from: wav, to: url, title: url.deletingPathExtension().lastPathComponent)
            progress(1)
            return
        }
        let graph = try AudioGraph(state: state, offline: true, maxFrames: 4096)
        graph.apply(speed: speed, semitones: semitones, cents: cents)
        try graph.engine.start()
        defer { graph.engine.stop() }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat, frameCapacity: 4096) else {
            throw NSError(domain: "Unweave", code: 2, userInfo: [NSLocalizedDescriptionKey: "Couldn't allocate a render buffer."])
        }
        let startPos = state.pos
        let endPos = state.stopAt >= 0 ? state.stopAt : state.frames
        let span = max(1, endPos - startPos)
        // The output is exactly the source span at the new speed. Stopping when the mixer runs
        // out would cut the ending: the time-pitch unit reads ahead, so it still holds the last
        // ~0.1 s then. Rendering on pulls silence through and flushes it.
        let target = Int((Double(span) / max(0.25, speed)).rounded())
        var written = 0
        var attempts = target / 4096 + 64
        while written < target && attempts > 0 {
            attempts -= 1
            let status = try graph.engine.renderOffline(4096, to: buffer)
            guard status == .success else { break }
            let keep = min(Int(buffer.frameLength), target - written)
            buffer.frameLength = AVAudioFrameCount(keep)
            try file.write(from: buffer)
            written += keep
            progress(min(1, Double(written) / Double(target)))
        }
        progress(1)
    }

    /// Writes stems as-is (no speed/pitch), transcoded to the chosen format.
    static func exportStems(songID: UUID, kinds: [StemKind], title: String, to folder: URL,
                            format: ExportFormat, progress: @escaping (Double) -> Void) throws {
        for (i, k) in kinds.enumerated() {
            let dest = SaveLocation.unique(folder.appendingPathComponent(SaveLocation.fileName("\(title) - \(k.title).\(format.ext)")))
            try convert(Paths.stem(songID, k), to: dest, format: format, title: "\(title) - \(k.title)")
            progress(Double(i + 1) / Double(kinds.count))
        }
    }

    /// Saves a copy of a whole song (a library WAV) into `folder`, never over an existing file.
    static func saveCopy(of src: URL, title: String, format: ExportFormat, in folder: URL) throws -> URL {
        let dest = SaveLocation.unique(folder.appendingPathComponent(SaveLocation.fileName("\(title).\(format.ext)")))
        try convert(src, to: dest, format: format, title: title)
        return dest
    }

    /// One library WAV written as-is (no speed/pitch) in the chosen format.
    static func convert(_ src: URL, to dest: URL, format: ExportFormat, title: String) throws {
        if format == .mp3 { return try encodeMP3(from: src, to: dest, title: title) }
        let input = try AVAudioFile(forReading: src)
        let out = try AVAudioFile(forWriting: dest, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 65536) else { return }
        while input.framePosition < input.length {
            try input.read(into: buf)
            if buf.frameLength == 0 { break }
            try out.write(from: buf)
        }
    }
}
