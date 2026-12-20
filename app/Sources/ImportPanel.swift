import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationWillFinishLaunching(_ notification: Notification) { Appearance.saved.apply() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model?.persistPractice() }
    func application(_ application: NSApplication, open urls: [URL]) { model?.importFiles(urls) }
}

enum ImportPanel {
    static func run(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio, .movie, .mpeg4Movie, .quickTimeMovie, .mp3, .wav, .aiff]
        panel.message = "Choose songs or videos to pull apart"
        if panel.runModal() == .OK { model.importFiles(panel.urls) }
    }
}

/// Asks where to save a file. For automated testing, launching the app with UNWEAVE_SAVE_DIR set
/// skips the panel and saves into that folder under the suggested name.
enum SaveLocation {
    static var testFolder: URL? {
        guard let dir = ProcessInfo.processInfo.environment["UNWEAVE_SAVE_DIR"], !dir.isEmpty else { return nil }
        return URL(fileURLWithPath: dir, isDirectory: true)
    }

    /// Shows the saved file in Finder (skipped in automated tests).
    static func reveal(_ urls: [URL]) {
        if testFolder == nil { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    /// Asks for a folder to export into.
    @MainActor
    static func askFolder(prompt: String) -> URL? {
        if let dir = testFolder { return dir }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// A song title made safe as a file name: "/" would make a folder ("AC/DC"), ":" shows as "/" in Finder.
    static func fileName(_ s: String) -> String {
        s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    /// `url`, or "name 2.ext", "name 3.ext"… if a file of that name is already there.
    static func unique(_ url: URL) -> URL {
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var candidate = url, n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    @MainActor
    static func ask(title: String, name: String, types: [UTType], message: String? = nil) -> URL? {
        let name = fileName(name)
        if let dir = testFolder { return dir.appendingPathComponent(name) }
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = types
        if let message { panel.message = message }
        return panel.runModal() == .OK ? panel.url : nil
    }
}
