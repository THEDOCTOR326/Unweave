import AVFoundation
import Foundation

enum ImportError: LocalizedError {
    case drm, noAudio, unreadable(String), tooLong
    var errorDescription: String? {
        switch self {
        case .drm: return "That file is protected by DRM. Streaming tracks (like Apple Music downloads) can't be opened by any app. Purchased iTunes songs and your own files work."
        case .noAudio: return "That file has no audio track."
        case .unreadable(let why): return "Couldn't read that file. \(why)"
        case .tooLong: return "That's over 3 hours long. Unweave takes songs up to 3 hours."
        }
    }
}

/// Decodes any audio or video file AVFoundation understands into 44.1 kHz stereo Float32 WAV.
enum Importer {
    static let sampleRate: Double = 44100
    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "aifc", "flac", "caf", "alac", "mp4", "mov", "m4v", "3gp", "wma", "ogg", "opus"]

    static func canImport(_ url: URL) -> Bool { audioExtensions.contains(url.pathExtension.lowercased()) }

    /// Returns the duration in seconds.
    static func decode(_ source: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws -> Double {
        let asset = AVURLAsset(url: source)
        if (try? await asset.load(.hasProtectedContent)) == true { throw ImportError.drm }
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { throw ImportError.noAudio }
        let duration = try await asset.load(.duration).seconds
        // The library copy is a WAV, whose header can't hold more than ~3 h 23 min at this quality.
        guard duration <= 3 * 3600 else { throw ImportError.tooLong }

        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ImportError.unreadable(reader.error?.localizedDescription ?? "")
        }
        // Written beside the destination and renamed when complete: a failed or interrupted import
        // leaves no half-written original for Retry to split.
        let part = dest.appendingPathExtension("part")
        defer { try? FileManager.default.removeItem(at: part) }
        let writer = try WAVWriter(url: part, channels: 2, sampleRate: Int(sampleRate))
        var framesWritten = 0
        let expected = max(1.0, duration * sampleRate)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<CChar>?
            if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == kCMBlockBufferNoErr, let p = ptr {
                // Block may be non-contiguous; fall back to copy if needed.
                if CMBlockBufferIsRangeContiguous(block, atOffset: 0, length: length) {
                    writer.append(UnsafeRawPointer(p), bytes: length)
                } else {
                    var data = Data(count: length)
                    data.withUnsafeMutableBytes { raw in
                        _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
                    }
                    data.withUnsafeBytes { raw in writer.append(raw.baseAddress!, bytes: length) }
                }
                framesWritten += length / 8
                progress(min(1, Double(framesWritten) / expected))
            }
        }
        if reader.status == .failed { throw ImportError.unreadable(reader.error?.localizedDescription ?? "") }
        try writer.finish()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: part, to: dest)
        return Double(framesWritten) / sampleRate
    }
}

/// Minimal streaming WAV writer (IEEE float, interleaved).
final class WAVWriter {
    private let handle: FileHandle
    private var dataBytes: Int = 0
    let channels: Int
    let sampleRate: Int

    init(url: URL, channels: Int, sampleRate: Int) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        self.channels = channels
        self.sampleRate = sampleRate
        handle.write(header(dataBytes: 0))
    }

    func append(_ ptr: UnsafeRawPointer, bytes: Int) {
        handle.write(Data(bytes: ptr, count: bytes))
        dataBytes += bytes
    }

    func finish() throws {
        try handle.seek(toOffset: 0)
        handle.write(header(dataBytes: dataBytes))
        try handle.close()
    }

    private func header(dataBytes: Int) -> Data {
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(truncatingIfNeeded: v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(truncatingIfNeeded: v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + dataBytes)
        d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(3); u16(channels); u32(sampleRate)
        u32(sampleRate * channels * 4); u16(channels * 4); u16(32)
        d.append("data".data(using: .ascii)!); u32(dataBytes)
        return d
    }
}
