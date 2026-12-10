import AppKit
import SwiftUI

enum Phase: Equatable {
    case idle
    case listening(handsFree: Bool)
    case transcribing
    case done
    case copied            // no Accessibility access: nothing typed (text is kept in history)
    case message(String)   // errors and hints
}

/// The dictation state machine: key → record → engine → paste.
final class Dictator: ObservableObject {
    static let barCount = 26

    @Published var phase: Phase = .idle
    @Published var levels: [Float] = Array(repeating: 0, count: Dictator.barCount)
    @Published var engineReady = false
    @Published var elapsed: TimeInterval = 0

    let recorder = Recorder()
    let engine = EngineClient()
    let hotkey = Hotkey()

    private var startedAt = Date()
    private var lastTapAt = Date.distantPast
    private var targetApp: String?
    private var tick: Timer?
    private var resetWork: DispatchWorkItem?

    var isListening: Bool { if case .listening = phase { return true }; return false }
    var isHandsFree: Bool { phase == .listening(handsFree: true) }

    func boot() {
        engine.onReadyChange = { [weak self] r in
            self?.engineReady = r
            // The engine owns the starter word list and writes dictionary.json on first start.
            if r { Store.shared.loadDictionary() }
        }
        engine.start()
        recorder.onLevel = { [weak self] l in
            DispatchQueue.main.async { self?.push(level: l) }
        }
        hotkey.onPress = { [weak self] in self?.keyDown() }
        hotkey.onRelease = { [weak self] held in self?.keyUp(heldFor: held) }
        hotkey.onChord = { [weak self] in self?.cancel(quiet: true) }
        hotkey.onEscape = { [weak self] in if self?.isListening == true { self?.cancel(quiet: false) } }
        hotkey.install()
    }

    // MARK: key handling

    private func keyDown() {
        switch phase {
        case .listening(handsFree: true): finish()  // tap to end hands-free
        case .listening, .transcribing: break
        default: start(handsFree: false)
        }
    }

    private func keyUp(heldFor: TimeInterval) {
        guard phase == .listening(handsFree: false) else { return }
        if heldFor < 0.25 {
            // A tap, not a hold. Two taps in a row = hands-free.
            if Date().timeIntervalSince(lastTapAt) < 0.45 {
                lastTapAt = .distantPast
                withAnimation(Motion.spring) { phase = .listening(handsFree: true) }
            } else {
                lastTapAt = Date()
                cancel(quiet: true)
            }
            return
        }
        finish()
    }

    /// Clicking the pill: start hands-free, or finish if already listening.
    func pillClicked() {
        if isListening { finish() } else if case .transcribing = phase {} else { start(handsFree: true) }
    }

    // MARK: flow

    func start(handsFree: Bool) {
        resetWork?.cancel()
        guard engineReady else { flash(.message("Motoren starter stadig…")); return }
        guard AVCaptureAuthorization.granted else {
            AVCaptureAuthorization.request()
            flash(.message("Giv Pladder adgang til mikrofonen"))
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        do { try recorder.start() } catch {
            flash(.message(error.localizedDescription)); return
        }
        startedAt = Date()
        elapsed = 0
        Sounds.start()
        withAnimation(Motion.spring) { phase = .listening(handsFree: handsFree) }
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.elapsed = Date().timeIntervalSince(self.startedAt)
        }
    }

    func cancel(quiet: Bool) {
        guard isListening else { return }
        tick?.invalidate()
        _ = recorder.stop()
        if !quiet { Sounds.cancel() }
        withAnimation(Motion.spring) { phase = .idle }
        levels = Array(repeating: 0, count: Dictator.barCount)
    }

    func finish() {
        guard isListening else { return }
        tick?.invalidate()
        let (pcm, seconds) = recorder.stop()
        let releasedAt = Date()
        Sounds.stop()
        withAnimation(Motion.spring) { phase = .transcribing }
        levels = Array(repeating: 0, count: Dictator.barCount)
        let engineChoice = Store.shared.engine
        let app = targetApp
        Task {
            do {
                let text = try await engine.transcribe(pcm, engine: engineChoice)
                await MainActor.run {
                    guard !text.isEmpty else { self.flash(.message("Jeg hørte ikke noget")); return }
                    let ok = Paster.insert(text + " ")
                    let ms = Int(Date().timeIntervalSince(releasedAt) * 1000)
                    Log.write("dictation \(String(format: "%.1f", seconds))s → \(ms) ms in \(app ?? "?")")
                    Store.shared.add(Dictation(date: Date(), text: text, seconds: seconds, latencyMs: ms, app: app))
                    self.flash(ok ? .done : .copied, for: ok ? 0.7 : 4)
                }
            } catch {
                await MainActor.run { self.flash(.message("Noget gik galt: \(error.localizedDescription)")) }
                Log.write("transcribe failed: \(error)")
            }
        }
    }

    /// Show a transient state, then settle back to idle. Messages stay long enough to read.
    func flash(_ p: Phase, for seconds: Double = 3.5) {
        withAnimation(Motion.spring) { phase = p }
        resetWork?.cancel()
        let w = DispatchWorkItem { [weak self] in withAnimation(Motion.spring) { self?.phase = .idle } }
        resetWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func push(level: Float) {
        guard isListening else { return }
        // Smooth a little so the wave breathes rather than flickers.
        let last = levels.last ?? 0
        let v = level > last ? level : last * 0.6 + level * 0.4
        levels.removeFirst()
        levels.append(v)
    }
}

enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Critically damped: no overshoot, settles calmly.
    static var spring: Animation { reduce ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1.0) }
}

enum Sounds {
    private static func play(_ name: String, _ vol: Float) {
        guard Store.shared.sounds, let s = NSSound(named: NSSound.Name(name)) else { return }
        s.volume = vol
        s.play()
    }
    static func start() { play("Tink", 0.25) }
    static func stop() { play("Pop", 0.2) }
    static func cancel() { play("Funk", 0.15) }
}

import AVFoundation
enum AVCaptureAuthorization {
    static var granted: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    static var status: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    static func request() { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
}
