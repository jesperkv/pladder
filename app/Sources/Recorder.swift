import AVFoundation
import Foundation

/// Captures the microphone as 16 kHz mono Int16 PCM while dictating, and reports a level
/// (0…1) ~60 times a second for the waveform. The engine only runs while you dictate,
/// so the orange mic dot is only on while you talk.
final class Recorder {
    private let engine = AVAudioEngine()
    private let outFmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var conv: AVAudioConverter?
    private var monoFmt: AVAudioFormat?
    private let q = DispatchQueue(label: "pladder.recorder")
    private var pcm = Data()
    private(set) var running = false
    private var startedAt = Date()
    var onLevel: ((Float) -> Void)?
    /// Every new piece of 16 kHz audio, in order, on the recorder's queue (for live chunking).
    var onPCM: ((Data) -> Void)?

    func start() throws {
        try q.sync {
            guard !running else { return }
            pcm.removeAll(keepingCapacity: true)
            let input = engine.inputNode
            let inFmt = input.outputFormat(forBus: 0)
            guard inFmt.sampleRate > 0,
                  let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFmt.sampleRate, channels: 1, interleaved: false)
            else { throw NSError(domain: "Pladder", code: 1, userInfo: [NSLocalizedDescriptionKey: "Ingen mikrofon"]) }
            monoFmt = mono
            conv = AVAudioConverter(from: mono, to: outFmt)
            input.installTap(onBus: 0, bufferSize: 512, format: inFmt) { [weak self] buf, _ in self?.onInput(buf) }
            engine.prepare()
            do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
            running = true
            startedAt = Date()
        }
    }

    /// Stops and returns the audio captured so far plus its duration in seconds.
    func stop() -> (Data, Double) {
        q.sync {
            guard running else { return (Data(), 0) }
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
            return (pcm, Double(pcm.count / 2) / 16000)
        }
    }

    private func onInput(_ buf: AVAudioPCMBuffer) {
        guard let mono = monoFmt, let conv = conv, let src = buf.floatChannelData else { return }
        let n = buf.frameLength
        guard n > 0, let m = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: n) else { return }
        m.frameLength = n
        // Channel 0 only: dictation is one voice, and mixing channels can cancel out.
        memcpy(m.floatChannelData![0], src[0], Int(n) * MemoryLayout<Float>.size)
        var s: Float = 0
        for i in 0..<Int(n) { s += src[0][i] * src[0][i] }
        let rms = sqrt(s / Float(n))
        // -55 dB … -10 dB → 0 … 1
        let db = 20 * log10(max(rms, 1e-6))
        let level = min(1, max(0, (db + 55) / 45))
        onLevel?(level)
        let cap = AVAudioFrameCount(Double(n) * 16000.0 / mono.sampleRate) + 32
        guard let ob = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        conv.convert(to: ob, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return m
        }
        if ob.frameLength > 0 {
            let d = Data(bytes: ob.int16ChannelData![0], count: Int(ob.frameLength) * 2)
            q.async { if self.running { self.pcm.append(d); self.onPCM?(d) } }
        }
    }
}
