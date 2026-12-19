import AVFoundation
import AudioToolbox
import Darwin
import Foundation

/// A memory-mapped 32-bit float WAV file (interleaved). No decoding, no big RAM buffers.
final class MappedWAV {
    let frames: Int
    let channels: Int
    let sampleRate: Int
    let samples: UnsafePointer<Float>
    private let base: UnsafeMutableRawPointer
    private let length: Int

    init?(url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 44 else { close(fd); return nil }
        let len = Int(st.st_size)
        guard let p = mmap(nil, len, PROT_READ, MAP_PRIVATE, fd, 0), p != MAP_FAILED else { close(fd); return nil }
        close(fd)
        base = p
        length = len
        let bytes = p.assumingMemoryBound(to: UInt8.self)
        func u32(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24 }
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func tag(_ o: Int) -> String { String(bytes: (0..<4).map { bytes[o + $0] }, encoding: .ascii) ?? "" }
        guard tag(0) == "RIFF", tag(8) == "WAVE" else { munmap(p, len); return nil }
        var off = 12
        var fmtTag = 0, ch = 0, sr = 0, bits = 0
        var dataOff = -1, dataLen = 0
        while off + 8 <= len {
            let id = tag(off), size = u32(off + 4)
            if id == "fmt " {
                fmtTag = u16(off + 8); ch = u16(off + 10); sr = u32(off + 12); bits = u16(off + 22)
                if fmtTag == 0xFFFE, size >= 40 { fmtTag = u16(off + 8 + 24) } // extensible: sub-format GUID
            } else if id == "data" {
                dataOff = off + 8
                dataLen = (size == 0xFFFF_FFFF || dataOff + size > len) ? len - dataOff : size
                break
            }
            off += 8 + size + (size & 1)
        }
        guard dataOff > 0, fmtTag == 3, bits == 32, ch >= 1 else { munmap(p, len); return nil }
        channels = ch
        sampleRate = sr
        frames = dataLen / (4 * ch)
        samples = UnsafePointer((p + dataOff).assumingMemoryBound(to: Float.self))
        madvise(p, len, MADV_SEQUENTIAL)
    }

    deinit { munmap(base, length) }

    /// Peak envelope (mono max-abs) in buckets of `bucket` frames. Runs off the main thread.
    func peaks(bucket: Int = 512) -> [Float] {
        let count = (frames + bucket - 1) / bucket
        var out = [Float](repeating: 0, count: count)
        let s = samples, ch = channels
        for b in 0..<count {
            let start = b * bucket, end = min(frames, start + bucket)
            var m: Float = 0
            var i = start
            while i < end {
                let v = ch == 2 ? (abs(s[i * 2]) + abs(s[i * 2 + 1])) * 0.5 : abs(s[i * ch])
                if v > m { m = v }
                i += 2 // every other frame is plenty for drawing
            }
            out[b] = m
        }
        return out
    }
}

/// One stem in the render graph.
final class RenderTrack {
    let audio: MappedWAV
    var target: Float = 1   // set by the main thread
    var current: Float = 1  // smoothed on the audio thread
    var panL: Float = 1, panR: Float = 1
    var meter: Float = 0
    var cueOnly = false     // with a cue feed: heard only on the cue outputs
    init(_ a: MappedWAV) { audio = a }
}

/// State shared between the main thread and the render callback. Plain stored values: the audio
/// thread never locks or allocates. The main thread only writes scalars; `pendingSeek` hands over seeks.
final class RenderState {
    let sr: Double = 44100
    var tracks: [RenderTrack] = []
    var frames = 0

    var playing = false
    var pos = 0
    var pendingSeek = -1
    var ended = false
    var stopAt = -1               // export: stop when reaching this frame (if not looping)

    var loopOn = false
    var loopStart = 0
    var loopEnd = 0
    var loopCount = 0
    var wrapped = false           // the mixer went back to the loop start since the last seek
    var gapFrames = 0             // silence (with count clicks) between loop repeats, source frames
    var gapRemaining = 0
    var gapTotal = 0

    var countInRemaining = 0
    var countInTotal = 0
    var beatLen = 22050           // source frames per beat (from BPM)
    var beatsPerBar = 4

    var master: Float = 1
    var cueHasMusic = true        // with a cue feed: it carries the music too, not just the click
    var clickOn = false
    var clickGain: Float = 0.7
    var clickFreqScale: Float = 1 // pitch compensation so the click stays put when transposing
    var clickOffset = 0
    var beatFrames: [Int] = []
    var beatAccent: [Bool] = []
    var nextBeat = 0
    var clickPhase = Int.max
    var clickAccent = false
    private let clickLen = 1600

    func resyncBeat() {
        var lo = 0, hi = beatFrames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if beatFrames[mid] + clickOffset < pos { lo = mid + 1 } else { hi = mid }
        }
        nextBeat = lo
    }

    @inline(__always) private func clickSample() -> Float {
        guard clickPhase < clickLen else { return 0 }
        let t = Float(clickPhase) / 44100
        let f: Float = (clickAccent ? 1760 : 1175) * clickFreqScale
        let env = expf(-t / 0.006) * (clickAccent ? 1.0 : 0.7)
        clickPhase += 1
        return sinf(2 * .pi * f * t) * env * clickGain
    }

    /// Fills `n` frames of non-interleaved stereo. With cue buffers (a cue feed is routed to its
    /// own outputs), the click and count-in go only to the cue pair, cue-only parts go only there,
    /// and the music goes there too when `cueHasMusic`.
    func render(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int,
                cueL: UnsafeMutablePointer<Float>? = nil, cueR: UnsafeMutablePointer<Float>? = nil) {
        L.update(repeating: 0, count: n)
        R.update(repeating: 0, count: n)
        let cue = cueL != nil && cueR != nil
        let CL = cueL ?? L, CR = cueR ?? R   // click destination
        if cue { CL.update(repeating: 0, count: n); CR.update(repeating: 0, count: n) }
        if pendingSeek >= 0 {
            pos = max(0, min(frames, pendingSeek))
            pendingSeek = -1
            wrapped = false
            gapRemaining = 0
            clickPhase = .max
            resyncBeat()
        }
        guard playing else {
            for t in tracks { t.meter *= 0.8 }
            return
        }
        var i = 0
        while i < n {
            // Count-in before playback, and the gap between loop repeats: clicks only.
            if countInRemaining > 0 || gapRemaining > 0 {
                let counting = countInRemaining > 0
                let total = counting ? countInTotal : gapTotal
                let remaining = counting ? countInRemaining : gapRemaining
                let k = total - remaining
                if beatLen > 0, k % beatLen == 0 {
                    clickPhase = 0
                    clickAccent = (k / beatLen) % max(1, beatsPerBar) == 0
                }
                let c = (counting || clickOn) ? clickSample() : 0
                CL[i] += c; CR[i] += c
                if counting { countInRemaining -= 1 } else { gapRemaining -= 1 }
                i += 1
                continue
            }
            var end = loopOn && loopEnd > loopStart ? min(loopEnd, frames) : frames
            if !loopOn, stopAt >= 0 { end = min(end, stopAt) }
            if pos >= end {
                if loopOn && loopEnd > loopStart {
                    pos = loopStart
                    loopCount += 1
                    wrapped = true
                    clickPhase = .max
                    resyncBeat()
                    if gapFrames > 0 { gapRemaining = gapFrames; gapTotal = gapFrames }
                    continue
                }
                playing = false
                ended = true
                break
            }
            let run = min(n - i, end - pos)
            // stems
            for t in tracks {
                let a = t.audio
                let s = a.samples
                let ch = a.channels
                let avail = max(0, min(run, a.frames - pos))
                var g = t.current
                let step = (t.target - g) / Float(max(1, run))
                let pl = t.panL * master, pr = t.panR * master
                let toMain = !cue || !t.cueOnly
                let toCue = cue && (t.cueOnly || cueHasMusic)
                var pk: Float = 0
                if g == 0 && step == 0 { t.meter *= 0.9; continue }
                if ch == 2 {
                    var j = 0
                    var idx = pos * 2
                    while j < avail {
                        let l = s[idx] * g, r = s[idx + 1] * g
                        if toMain { L[i + j] += l * pl; R[i + j] += r * pr }
                        if toCue { CL[i + j] += l * pl; CR[i + j] += r * pr }
                        let m = abs(l) > abs(r) ? abs(l) : abs(r)
                        if m > pk { pk = m }
                        g += step
                        idx += 2
                        j += 1
                    }
                } else {
                    var j = 0
                    while j < avail {
                        let v = s[(pos + j) * ch] * g
                        if toMain { L[i + j] += v * pl; R[i + j] += v * pr }
                        if toCue { CL[i + j] += v * pl; CR[i + j] += v * pr }
                        if abs(v) > pk { pk = abs(v) }
                        g += step
                        j += 1
                    }
                }
                t.current = t.target
                t.meter = max(pk, t.meter * 0.85)
            }
            // beat-synced click with accented downbeats
            if clickOn {
                var j = 0
                while j < run {
                    let p = pos + j
                    if nextBeat < beatFrames.count, beatFrames[nextBeat] + clickOffset <= p {
                        clickPhase = 0
                        clickAccent = nextBeat < beatAccent.count ? beatAccent[nextBeat] : false
                        nextBeat += 1
                    }
                    if clickPhase < clickLen {
                        let c = clickSample()
                        CL[i + j] += c; CR[i + j] += c
                    }
                    j += 1
                }
            } else if nextBeat < beatFrames.count, beatFrames[nextBeat] + clickOffset < pos + run {
                resyncBeatAfter(pos + run)
            }
            pos += run
            i += run
        }
    }

    private func resyncBeatAfter(_ p: Int) {
        while nextBeat < beatFrames.count, beatFrames[nextBeat] + clickOffset < p { nextBeat += 1 }
    }
}

/// Builds the AVAudioEngine graph: source node (our mixer) -> time/pitch -> output.
/// With an output plan that maps channels, the time/pitch unit feeds the output unit directly
/// (2 channels, or 4 with a cue feed) and the output unit's channel map places them on the
/// chosen device outputs. Otherwise it goes through the main mixer as plain stereo.
final class AudioGraph {
    let engine = AVAudioEngine()
    let timePitch = AVAudioUnitTimePitch()
    let state: RenderState
    private(set) var source: AVAudioSourceNode!
    static let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    static let cueFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, interleaved: false,
                                         channelLayout: AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4)!)

    init(state: RenderState, offline: Bool = false, maxFrames: AVAudioFrameCount = 4096, plan: OutputPlan? = nil) throws {
        self.state = state
        let st = state
        let live = !offline ? plan : nil
        let cue = live?.cue == true
        let fmt = cue ? AudioGraph.cueFormat : AudioGraph.format
        st.cueHasMusic = live?.cueHasMusic ?? true
        source = AVAudioSourceNode(format: fmt) { _, _, frameCount, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            guard buffers.count >= 2,
                  let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            if buffers.count >= 4,
               let cl = buffers[2].mData?.assumingMemoryBound(to: Float.self),
               let cr = buffers[3].mData?.assumingMemoryBound(to: Float.self) {
                st.render(l, r, Int(frameCount), cueL: cl, cueR: cr)
            } else {
                st.render(l, r, Int(frameCount))
            }
            return noErr
        }
        if offline {
            try engine.enableManualRenderingMode(.offline, format: AudioGraph.format, maximumFrameCount: maxFrames)
        }
        if let dev = live?.device, let au = engine.outputNode.audioUnit {
            var id = dev
            let err = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                           &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if err != noErr { throw NSError(domain: "Unweave", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "Couldn't switch to that audio device."]) }
        }
        engine.attach(source)
        engine.attach(timePitch)
        engine.connect(source, to: timePitch, format: fmt)
        if let map = live?.channelMap, let au = engine.outputNode.audioUnit {
            engine.connect(timePitch, to: engine.outputNode, format: fmt)
            var m = map
            let err = AudioUnitSetProperty(au, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Input, 0,
                                           &m, UInt32(m.count * MemoryLayout<Int32>.size))
            if err != noErr { throw NSError(domain: "Unweave", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "Couldn't set the output channels."]) }
        } else {
            engine.connect(timePitch, to: engine.mainMixerNode, format: fmt)
        }
        timePitch.overlap = 12
        engine.prepare()
    }

    /// The output unit's channel map as it stands (device channel -> feed channel), for checks.
    func currentChannelMap() -> [Int32]? {
        guard let au = engine.outputNode.audioUnit else { return nil }
        var size: UInt32 = 0
        guard AudioUnitGetPropertyInfo(au, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Input, 0, &size, nil) == noErr, size > 0 else { return nil }
        var map = [Int32](repeating: 0, count: Int(size) / MemoryLayout<Int32>.size)
        guard AudioUnitGetProperty(au, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Input, 0, &map, &size) == noErr else { return nil }
        return map
    }

    func apply(speed: Double, semitones: Int, cents: Int) {
        let cents = Float(semitones * 100 + cents)
        timePitch.rate = Float(speed)
        timePitch.pitch = cents
        timePitch.bypass = abs(speed - 1) < 0.0001 && cents == 0
        state.clickFreqScale = powf(2, -cents / 1200)
    }

    /// Source frames between what the mixer has rendered and what is audible.
    func latencyFrames(speed: Double) -> Int {
        let tp = timePitch.bypass ? 0 : timePitch.latency
        let io = engine.isInManualRenderingMode ? 0 : engine.outputNode.presentationLatency
        return Int((tp + io) * 44100 * speed)
    }
}
