import Foundation

/// One dictation. While you talk it watches for pauses and sends each finished phrase to the engine
/// right away, so when you let go only the last bit is left to transcribe.
/// Thread-safe: audio arrives on the recorder's queue, finish() is awaited from anywhere.
final class DictationSession {
    struct Outcome { let text: String; let command: String? }

    private let engine: EngineClient
    private let choice: Engine
    private let context: String
    private let commands: Bool
    private let q = DispatchQueue(label: "pladder.session")

    private var samples: [Int16] = []
    private var cut = 0                 // samples already sent off
    private var silentFrames = 0
    private var speechFrames = 0        // speech since the last cut
    private var chain: Task<[EngineClient.Result], Error>?
    private(set) var chunksSent = 0

    private static let frame = 480                // 30 ms at 16 kHz
    private static let speechRMS: Float = 0.016   // ≈ -36 dBFS, same as the engine's gate
    private static let pauseFrames = 20           // 0.6 s of quiet ends a phrase (shorter pauses happen mid-sentence)
    private static let minSpeechFrames = 80       // ≥ 2.4 s of talking before it's worth a chunk
    private static let maxChunk = 16000 * 24      // never let one chunk outgrow Whisper's 30 s window

    init(engine: EngineClient, choice: Engine, context: String?, commands: Bool) {
        self.engine = engine
        self.choice = choice
        self.context = context ?? ""
        self.commands = commands
    }

    func append(_ data: Data) {
        let new: [Int16] = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        q.async { self.ingest(new) }
    }

    private func ingest(_ new: [Int16]) {
        let start = samples.count
        samples.append(contentsOf: new)
        // Walk whole frames that just completed.
        var f = (start / Self.frame) * Self.frame
        while f + Self.frame <= samples.count {
            var s: Float = 0
            for i in f..<(f + Self.frame) { let x = Float(samples[i]) / 32768; s += x * x }
            if sqrt(s / Float(Self.frame)) > Self.speechRMS { speechFrames += 1; silentFrames = 0 } else { silentFrames += 1 }
            f += Self.frame
            if silentFrames >= Self.pauseFrames && speechFrames >= Self.minSpeechFrames {
                send(upTo: f - silentFrames * Self.frame / 2)  // cut in the middle of the pause
            } else if f - cut >= Self.maxChunk {
                send(upTo: f)
            }
        }
    }

    private func send(upTo end: Int) {
        guard end > cut else { return }
        let piece = Array(samples[cut..<end])
        cut = end
        speechFrames = 0
        chunksSent += 1
        enqueue(piece, task: "transcribe")
    }

    /// Chunks run one after another: each one gets the text before it as context.
    private func enqueue(_ piece: [Int16], task: String) {
        let prev = chain
        let (engine, choice, context, commands) = (self.engine, self.choice, self.context, self.commands)
        chain = Task {
            var done = try await prev?.value ?? []
            let soFar = Self.join(done.map(\.text))
            let ctx = soFar.isEmpty ? context : context + (context.isEmpty ? "" : " ") + soFar
            let data = piece.withUnsafeBufferPointer { Data(buffer: $0) }
            done.append(try await engine.transcribe(data, engine: choice, task: task, context: ctx, commands: commands))
            return done
        }
    }

    /// Call after the recorder has stopped. `translate` re-does the whole recording in English.
    func finish(translate: Bool) async throws -> Outcome {
        let results: [EngineClient.Result] = try await withCheckedThrowingContinuation { cont in
            q.async {
                if translate {
                    self.chain?.cancel()
                    self.chain = nil
                    let all = self.samples
                    self.cut = all.count
                    self.enqueue(all, task: "translate")
                } else if self.samples.count > self.cut {
                    self.send(upTo: self.samples.count)  // the tail after the last pause
                }
                let c = self.chain
                Task {
                    do { cont.resume(returning: try await c?.value ?? []) } catch { cont.resume(throwing: error) }
                }
            }
        }
        let spoken = results.filter { !$0.text.isEmpty || $0.command != nil }
        if spoken.count == 1, let cmd = spoken[0].command { return Outcome(text: "", command: cmd) }
        return Outcome(text: Self.join(results.map(\.text)), command: nil)
    }

    /// Glues chunk texts. Whisper ends every chunk with a full stop; if the next chunk carries on
    /// in lower case, the sentence was split by a pause, so the stop goes.
    static func join(_ parts: [String]) -> String {
        var out = ""
        for p in parts where !p.isEmpty {
            if out.hasSuffix("."), !out.hasSuffix(".."), p.first?.isLowercase == true { out.removeLast() }
            if out.isEmpty || out.hasSuffix("\n") || p.first.map({ ".,!?:;".contains($0) }) == true { out += p }
            else { out += " " + p }
        }
        return out
    }
}
