import Foundation
import SwiftUI

/// Brings in a song from a YouTube video (its best audio, through the engine) or from a direct link to an
/// audio or video file (your own server, a cloud-storage file link, a podcast episode). Other streaming
/// sites are refused.
enum LinkImport {
    enum Failure: LocalizedError {
        case notALink, insecure, streaming(String), notOneVideo, webPage, notMedia(String), http(Int), tooBig
        var errorDescription: String? {
            switch self {
            case .notALink: return "That doesn't look like a link. Paste a full address starting with https://."
            case .insecure: return "Use an https:// link."
            case .streaming(let site): return "\(site) streams music but doesn't offer the file, so Unweave can't bring it in. Use a direct link to an audio or video file you have the right to use."
            case .notOneVideo: return "Paste a link to one video, not a playlist or channel."
            case .webPage: return "That link opens a web page, not a file. Look for a direct download link that ends in a file like .mp3, .m4a or .wav."
            case .notMedia(let type): return "That link gives a \(type) file, not audio or video."
            case .http(let code): return "The server answered with error \(code)."
            case .tooBig: return "That file is over 2 GB."
            }
        }
    }

    static let maxBytes: Int64 = 2_000_000_000

    private static let streamingHosts: [(String, String)] = [
        ("spotify.com", "Spotify"), ("music.apple.com", "Apple Music"), ("soundcloud.com", "SoundCloud"),
        ("tidal.com", "TIDAL"), ("deezer.com", "Deezer"), ("music.amazon.com", "Amazon Music"),
        ("tiktok.com", "TikTok"), ("instagram.com", "Instagram"), ("bandcamp.com", "Bandcamp"),
    ]

    private static let mimeExtensions: [String: String] = [
        "audio/mpeg": "mp3", "audio/mp3": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a", "audio/m4a": "m4a",
        "audio/aac": "aac", "audio/wav": "wav", "audio/x-wav": "wav", "audio/wave": "wav", "audio/vnd.wave": "wav",
        "audio/flac": "flac", "audio/x-flac": "flac", "audio/aiff": "aiff", "audio/x-aiff": "aiff",
        "audio/ogg": "ogg", "audio/opus": "opus", "video/mp4": "mp4", "video/quicktime": "mov", "video/x-m4v": "m4v",
    ]

    /// Checks the text before anything is downloaded.
    static func validate(_ text: String) throws -> URL {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: t), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            throw Failure.notALink
        }
        let local = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local")
        guard scheme == "https" || (scheme == "http" && local) else {
            throw scheme == "http" ? Failure.insecure : Failure.notALink
        }
        if let site = streamingHosts.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) }) {
            throw Failure.streaming(site.1)
        }
        if isYouTube(url) && !isOneVideo(url) { throw Failure.notOneVideo }
        return url
    }

    /// youtube.com and its subdomains (www, m, music), and youtu.be.
    static func isYouTube(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    /// A link to one video: watch?v=…, youtu.be/…, /shorts/…, /live/… (a playlist attached to a video is ignored).
    private static func isOneVideo(_ url: URL) -> Bool {
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host?.lowercased() == "youtu.be" { return parts.count == 1 }
        if parts == ["watch"] {
            let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            return !(v ?? "").isEmpty
        }
        return parts.count == 2 && ["shorts", "live"].contains(parts[0])
    }

    /// Downloads a YouTube video's best audio through the engine, returning the decoded file and the video's title.
    static func fetchYouTube(_ url: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, String) {
        var stage = 1  // only the download stage reports progress; reading the audio afterwards is quick
        let done = try await EngineClient().run(["fetch", "--url", url.absoluteString, "--out", folder.path]) { event in
            switch event {
            case .stage(_, _, let index, _): stage = index
            case .progress(let p) where stage == 1: progress(p)
            default: break
            }
        }
        guard let path = done["path"] as? String else { throw URLError(.cannotDecodeContentData) }
        return (URL(fileURLWithPath: path), done["title"] as? String ?? "YouTube audio")
    }

    /// The song's name: the server's file name if it gives one, else the link's last part.
    static func suggestedTitle(_ url: URL, response: URLResponse?) -> String {
        if let name = response?.suggestedFilename, !name.isEmpty, name != "Unknown" {
            return (name as NSString).deletingPathExtension
        }
        let last = url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        return last.isEmpty || last == "/" ? (url.host ?? "Linked song") : last
    }

    /// Downloads the file into `folder`, returning the local file and a title.
    static func download(_ url: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, String) {
        let loader = Downloader(progress: progress)
        let (temp, response) = try await loader.run(url)
        defer { try? FileManager.default.removeItem(at: temp) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.http(http.statusCode)
        }
        let mime = (response.mimeType ?? "").lowercased()
        let urlExt = url.pathExtension.lowercased()
        let nameExt = (response.suggestedFilename.map { ($0 as NSString).pathExtension.lowercased() }) ?? ""
        let ext: String
        if Importer.audioExtensions.contains(nameExt) { ext = nameExt }
        else if Importer.audioExtensions.contains(urlExt) { ext = urlExt }
        else if let e = mimeExtensions[mime] { ext = e }
        else if mime.hasPrefix("text/html") || mime.hasPrefix("application/xhtml") { throw Failure.webPage }
        else if mime.hasPrefix("audio/") || mime.hasPrefix("video/") || mime == "application/octet-stream" || mime.isEmpty { ext = "m4a" }
        else { throw Failure.notMedia(mime) }
        if mime.hasPrefix("text/html") { throw Failure.webPage }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("download.\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        return (dest, suggestedTitle(url, response: response))
    }

    /// One download with progress, as async/await.
    private final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let progress: @Sendable (Double) -> Void
        private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
        private let lock = NSLock()

        init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

        func run(_ url: URL) async throws -> (URL, URLResponse) {
            let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            var request = URLRequest(url: url)
            request.setValue("Unweave", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { c in
                    lock.withLock { continuation = c }
                    task.resume()
                }
            } onCancel: { task.cancel() }
        }

        private func finish(_ result: Result<(URL, URLResponse), Error>) {
            let c = lock.withLock { () -> CheckedContinuation<(URL, URLResponse), Error>? in
                defer { continuation = nil }
                return continuation
            }
            c?.resume(with: result)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > LinkImport.maxBytes || totalBytesExpectedToWrite > LinkImport.maxBytes {
                downloadTask.cancel(); finish(.failure(Failure.tooBig)); return
            }
            if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            // the system deletes `location` when this returns, so keep a copy
            let keep = FileManager.default.temporaryDirectory.appendingPathComponent("unweave-link-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: location, to: keep)
                guard let response = downloadTask.response else { throw URLError(.badServerResponse) }
                finish(.success((keep, response)))
            } catch {
                finish(.failure(error))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error)) }
        }
    }
}

/// Where "Keep whole" saves its copy, and in which format. Set in Settings → Downloads.
enum DownloadSettings {
    static var folder: URL {
        get {
            if let dir = SaveLocation.testFolder { return dir }
            if let p = UserDefaults.standard.string(forKey: "downloadFolder"), !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        }
        set { UserDefaults.standard.set(newValue.path, forKey: "downloadFolder") }
    }
    static var format: ExportFormat {
        get { ExportFormat(rawValue: UserDefaults.standard.string(forKey: "downloadFormat") ?? "") ?? .alac }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "downloadFormat") }
    }
}

struct LinkImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String? = nil
    @State private var keepWholeDefault = false  // a retry defaults to the button used the first time

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a song from a link").font(.system(size: 17, weight: .bold))
            Text("Paste a YouTube link, or a direct link to an audio or video file. Other streaming sites aren't supported.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            TextField("https://www.youtube.com/watch?v=…", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit { go(keepWhole: keepWholeDefault) }
            if let problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Keep whole") { go(keepWhole: true) }
                    .keyboardShortcut(keepWholeDefault ? .defaultAction : nil)
                    .help("Add the song without splitting it, and save a copy (Settings → Downloads)")
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Split into parts") { go(keepWhole: false) }.keyboardShortcut(keepWholeDefault ? nil : .defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            if let retry = model.linkRetry {
                text = retry.link; problem = retry.problem; keepWholeDefault = retry.keepWhole; model.linkRetry = nil
            } else if let clip = NSPasteboard.general.string(forType: .string), (try? LinkImport.validate(clip)) != nil {
                text = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func go(keepWhole: Bool) {
        do {
            let url = try LinkImport.validate(text)
            model.importLink(url, keepWhole: keepWhole)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
