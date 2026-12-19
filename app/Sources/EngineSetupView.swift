import SwiftUI

/// Covers the window while a downloaded Unweave sets up its engine.
struct EngineSetupView: View {
    let setup: EngineSetupModel

    var body: some View {
        ZStack {
            Theme.bg.opacity(0.97).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                switch setup.phase {
                case .running(let step, let line):
                    Text("Setting up Unweave").font(.system(size: 22, weight: .bold))
                    Text("This happens once. Unweave downloads what it needs to separate songs on this Mac (about 500 MB); it takes 5–20 minutes.")
                        .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(step.prefix(1).uppercased() + step.dropFirst()).font(.headline)
                    }
                    Text(line.isEmpty ? " " : line).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    if let started = setup.started {
                        TimelineView(.periodic(from: started, by: 1)) { ctx in
                            let s = Int(ctx.date.timeIntervalSince(started))
                            Text(String(format: "%d:%02d elapsed", s / 60, s % 60)).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                case .failed(let why):
                    Text("Setup didn't finish").font(.system(size: 22, weight: .bold))
                    Text(why).foregroundStyle(Theme.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Text("Check the internet connection, then try again. What was already downloaded is kept.")
                        .foregroundStyle(Theme.muted)
                    HStack {
                        Button("Retry") { setup.startBundled() }.buttonStyle(AccentButtonStyle()).keyboardShortcut(.defaultAction)
                        if EngineClient.isConfigured {
                            Button("Later") { setup.later() }
                                .help("Keep using the engine you have; choose Unweave › Set Up Engine… to try again")
                        }
                        Button("Quit") { NSApp.terminate(nil) }
                    }
                default:
                    EmptyView()
                }
            }
            .frame(width: 520, alignment: .leading)
            .padding(32)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.raised))
        }
    }
}
