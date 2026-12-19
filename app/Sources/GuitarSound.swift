import AVFoundation
import Observation

/// Guitar sound for the Guitar window, from the General MIDI instruments built into macOS
/// (no recorded samples ship with the app), and a metronome and progression player on one clock.
@Observable final class GuitarSound {
    enum Voice: String, CaseIterable, Identifiable, Codable {
        case steel = "Steel-string acoustic", nylon = "Nylon-string", jazz = "Jazz electric", clean = "Clean electric"
        case bass = "Electric bass" // used whenever the instrument is bass
        var id: String { rawValue }
        var program: UInt8 {
            switch self {
            case .nylon: return 24
            case .steel: return 25
            case .jazz: return 26
            case .clean: return 27
            case .bass: return 33
            }
        }
    }

    static let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")

    static func load(_ sampler: AVAudioUnitSampler, voice: Voice) throws {
        try sampler.loadSoundBankInstrument(at: bank, program: voice.program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
    }

    /// The drum kit, for its wood blocks.
    static func loadClick(_ sampler: AVAudioUnitSampler) throws {
        try sampler.loadSoundBankInstrument(at: bank, program: 0, bankMSB: UInt8(kAUSampler_DefaultPercussionBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
    }

    static let clickKeys = (strong: UInt8(76), weak: UInt8(77)) // high and low wood block

    // MARK: What gets played

    struct Hit: Hashable {
        enum Level { case strong, medium, weak, sub }
        var beat: Double
        var key: Int
        var velocity: Int
        var duration: Double
        var level: Level = .weak
    }

    struct Meter: Hashable, Identifiable {
        let name: String
        let beats: Int
        let groups: [Int] // accent groups inside the bar
        var id: String { name }
    }

    static let meters = [
        Meter(name: "2/4", beats: 2, groups: [2]), Meter(name: "3/4", beats: 3, groups: [3]), Meter(name: "4/4", beats: 4, groups: [4]),
        Meter(name: "5/4", beats: 5, groups: [3, 2]), Meter(name: "6/8", beats: 6, groups: [3, 3]), Meter(name: "7/8", beats: 7, groups: [2, 2, 3]),
    ]

    /// One bar of clicks, one beat per click of the meter, each split into `subdivision` parts.
    static func clicks(meter: Meter, subdivision: Int, accents: Bool) -> [Hit] {
        var starts = Set<Int>(), at = 0
        for g in meter.groups { starts.insert(at); at += g }
        var out: [Hit] = []
        let sub = max(1, subdivision)
        for b in 0..<meter.beats {
            let level: Hit.Level = !accents ? .weak : (b == 0 ? .strong : (starts.contains(b) ? .medium : .weak))
            let (key, vel): (UInt8, Int) = level == .strong ? (clickKeys.strong, 127) : (level == .medium ? (clickKeys.strong, 80) : (clickKeys.weak, 95))
            out.append(Hit(beat: Double(b), key: Int(key), velocity: vel, duration: 0.1, level: level))
            for k in 1..<sub { out.append(Hit(beat: Double(b) + Double(k) / Double(sub), key: Int(clickKeys.weak), velocity: 45, duration: 0.1, level: .sub)) }
        }
        return out
    }

    /// Each chord strummed low to high on the first beat of its bar, then a lighter strum on each other beat.
    static func strums(chords: [[Int]], beatsPerChord: Int) -> [Hit] {
        var out: [Hit] = []
        for (i, notes) in chords.enumerated() {
            for b in 0..<beatsPerChord {
                let at = Double(i * beatsPerChord + b)
                for (k, n) in notes.sorted().enumerated() {
                    out.append(Hit(beat: at + Double(k) * 0.03, key: n, velocity: b == 0 ? 100 : 62, duration: b == beatsPerChord - 1 ? 0.95 : 0.9))
                }
            }
        }
        return out
    }

    // MARK: Engine

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let guitar = AVAudioUnitSampler()
    @ObservationIgnored private let click = AVAudioUnitSampler()
    @ObservationIgnored private var sequencer: AVAudioSequencer?
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var stopWork: DispatchWorkItem?
    @ObservationIgnored private var plucks: [UInt8: Int] = [:] // per note, how many times it was plucked

    var voice: Voice = .steel { didSet { if ready { try? Self.load(guitar, voice: voice) } } }
    var volume: Float = 0.8 { didSet { engine.mainMixerNode.outputVolume = volume } }
    private(set) var playing = false
    private(set) var loopBeats: Double = 0
    private(set) var bpm: Double = 90

    /// Starts the engine the first time anything plays.
    private func start() -> Bool {
        if ready { return true }
        engine.attach(guitar)
        engine.attach(click)
        engine.connect(guitar, to: engine.mainMixerNode, format: nil)
        engine.connect(click, to: engine.mainMixerNode, format: nil)
        do {
            try Self.load(guitar, voice: voice)
            try Self.loadClick(click)
            engine.mainMixerNode.outputVolume = volume
            try engine.start()
            ready = true
        } catch {
            NSLog("Guitar sound failed to start: \(error)")
        }
        return ready
    }

    func pluck(_ midi: Int, velocity: Int = 95) {
        guard start(), (0...127).contains(midi) else { return }
        let key = UInt8(midi)
        guitar.startNote(key, withVelocity: UInt8(max(1, min(127, velocity))), onChannel: 0)
        plucks[key, default: 0] += 1
        let mine = plucks[key]!
        // a newer pluck of the same note owns the stop, so a quick repeat isn't cut short
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.plucks[key] == mine else { return }
            self.guitar.stopNote(key, onChannel: 0)
        }
    }

    /// Strums notes low to high, like a downstroke.
    func strum(_ midis: [Int], gap: Double = 0.03) {
        for (i, n) in midis.sorted().enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * gap) { [weak self] in self?.pluck(n) }
        }
    }

    /// Plays guitar notes and clicks at `bpm` (beats are the meter's clicks). Loops forever unless `loop` is false.
    func play(notes: [Hit], clicks: [Hit], beats: Double, bpm: Double, loop: Bool) {
        stop()
        guard start(), beats > 0 else { return }
        let seq = AVAudioSequencer(audioEngine: engine)
        for (hits, unit) in [(notes, guitar), (clicks, click)] where !hits.isEmpty {
            let track = seq.createAndAppendTrack()
            track.destinationAudioUnit = unit
            for h in hits {
                track.addEvent(AVMIDINoteEvent(channel: 0, key: UInt32(h.key), velocity: UInt32(h.velocity), duration: h.duration), at: h.beat)
            }
            if loop {
                track.loopRange = AVBeatRange(start: 0, length: beats)
                track.isLoopingEnabled = true
                track.numberOfLoops = AVMusicTrackLoopCount.forever.rawValue
            }
        }
        self.bpm = bpm
        seq.rate = Float(bpm / 120) // a new sequence runs at 120 beats a minute
        seq.prepareToPlay()
        do { try seq.start() } catch { NSLog("Guitar sequence failed: \(error)"); return }
        sequencer = seq
        loopBeats = beats
        playing = true
        if !loop {
            let work = DispatchWorkItem { [weak self] in self?.stop() }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + beats * 60 / bpm + 1.2, execute: work)
        }
    }

    func setBPM(_ value: Double) {
        bpm = value
        sequencer?.rate = Float(value / 120)
    }

    func stop() {
        stopWork?.cancel()
        stopWork = nil
        sequencer?.stop()
        sequencer = nil
        playing = false
        for k in 0...127 { guitar.stopNote(UInt8(k), onChannel: 0) }
    }

    /// Where playback is, in beats since it started (keeps counting across loops).
    var position: Double { sequencer?.currentPositionInBeats ?? 0 }
}
