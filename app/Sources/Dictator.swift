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
    /// ⇧ held while dictating: this one comes out in English.
    @Published var translate = false
    @Published var canTranslate = false

    let recorder = Recorder()
    let engine = EngineClient()
    let hotkey = Hotkey()

    private var startedAt = Date()
    private var lastTapAt = Date.distantPast
    private var targetApp: String?
    private var tick: Timer?
    private var resetWork: DispatchWorkItem?
    private var session: DictationSession?
    private var startField: FocusField?

    var isListening: Bool { if case .listening = phase { return true }; return false }
    var isHandsFree: Bool { phase == .listening(handsFree: true) }

    func boot() {
        engine.onReadyChange = { [weak self] r in
            self?.engineReady = r
            // The engine owns the starter word list and writes dictionary.json on first start.
            if r {
                Store.shared.loadDictionary()
                guard let engine = self?.engine else { return }
                Task { [weak self] in
                    await engine.refreshCapabilities()
                    let can = engine.canTranslate
                    await MainActor.run { self?.canTranslate = can }
                }
            }
        }
        Memory.shared.onLearned = { [weak self] word in
            DispatchQueue.main.async {
                guard let self, case .idle = self.phase else { return }
                self.flash(.message(L("Lært: %@", word)), for: 2.2)
            }
        }
        engine.start()
        recorder.onLevel = { [weak self] l in
            DispatchQueue.main.async { self?.push(level: l) }
        }
        hotkey.onPress = { [weak self] in self?.keyDown() }
        hotkey.onRelease = { [weak self] held in self?.keyUp(heldFor: held) }
        hotkey.onChord = { [weak self] in self?.cancel(quiet: true) }
        hotkey.onShift = { [weak self] in
            guard let self, self.isListening, !self.translate else { return }
            withAnimation(Motion.spring) { self.translate = true }
        }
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
        guard engineReady else { flash(.message(L("Motoren starter stadig…"))); return }
        guard AVCaptureAuthorization.granted else {
            AVCaptureAuthorization.request()
            flash(.message(L("Giv Pladder adgang til mikrofonen")))
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        Memory.shared.checkForEdits()  // learn from the last one before you move on
        startField = FocusField.current()
        let store = Store.shared
        let s = DictationSession(engine: engine, choice: store.engine,
                                 context: store.useContext ? startField?.before : nil, commands: store.voiceCommands)
        session = s
        translate = false
        recorder.onPCM = { [weak s] d in s?.append(d) }
        do { try recorder.start() } catch {
            session = nil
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
        session = nil
        translate = false
        if !quiet { Sounds.cancel() }
        withAnimation(Motion.spring) { phase = .idle }
        levels = Array(repeating: 0, count: Dictator.barCount)
    }

    func finish() {
        guard isListening, let session else { return }
        tick?.invalidate()
        let (_, seconds) = recorder.stop()  // audio has already streamed into the session
        self.session = nil
        let releasedAt = Date()
        let wantsEnglish = translate
        Sounds.stop()
        withAnimation(Motion.spring) { phase = .transcribing }
        levels = Array(repeating: 0, count: Dictator.barCount)
        if wantsEnglish && !engine.canTranslate {
            flash(.message(L("Oversættelse er ikke installeret · ./install.sh --translate")), for: 4)
            translate = false
            return
        }
        let app = targetApp
        let field = startField
        Task {
            do {
                let out = try await session.finish(translate: wantsEnglish)
                await MainActor.run {
                    self.translate = false
                    // You may have ⌘Tab'ed while talking: the text goes to the app in front now.
                    let here = NSWorkspace.shared.frontmostApplication?.localizedName ?? app
                    self.deliver(out, field: field, seconds: seconds, releasedAt: releasedAt, app: here,
                                 chunks: session.chunksSent)
                }
            } catch {
                await MainActor.run {
                    self.translate = false
                    self.flash(.message(L("Noget gik galt: %@", error.localizedDescription)))
                }
                Log.write("transcribe failed: \(error)")
            }
        }
    }

    /// The one place text reaches the screen: live dictations and test feeds both end here.
    func deliver(_ out: DictationSession.Outcome, field: FocusField?, seconds: Double, releasedAt: Date,
                 app: String?, chunks: Int) {
        if out.command == "undo" {
            switch Memory.shared.undo() {
            case .done: flash(.done, for: 0.7)
            case .nothing: flash(.message(L("Der er ikke noget at fortryde")))
            case .notHere: flash(.message(L("Kan ikke fortryde her")))
            }
            return
        }
        guard !out.text.isEmpty else { flash(.message(L("Jeg hørte ikke noget"))); return }
        let store = Store.shared
        // Re-read the field now: shaping must match where the text actually lands.
        let now = FocusField.current() ?? field
        let typed = Shaper.shape(out.text, before: store.useContext ? now?.before : nil, words: store.words)
        let ok = Paster.insert(typed)
        let ms = Int(Date().timeIntervalSince(releasedAt) * 1000)
        Log.write("dictation \(String(format: "%.1f", seconds))s, \(chunks) live chunk(s) → \(ms) ms in \(app ?? "?")")
        if ok { Memory.shared.remember(typed, before: now) }
        store.add(Dictation(date: Date(), text: out.text, seconds: seconds, latencyMs: ms, app: app))
        flash(ok ? .done : .copied, for: ok ? 0.7 : 4)
    }

    /// Menu: take back the last dictation.
    func undoLast() {
        switch Memory.shared.undo() {
        case .done: flash(.done, for: 0.7)
        case .nothing: flash(.message(L("Der er ikke noget at fortryde")))
        case .notHere: flash(.message(L("Kan ikke fortryde her · klik i feltet først")))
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
