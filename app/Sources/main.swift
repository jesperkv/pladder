import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let dictator = Dictator()
    var pill: PillController!
    var hub: HubController!
    var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        dictator.boot()
        pill = PillController(dictator: dictator)
        hub = HubController(dictator: dictator)
        setupStatusItem()
        if CommandLine.arguments.contains("--debug") { DebugHooks.install(self) }
        // First run, or a permission is missing: open the window so it can be fixed.
        if !CommandLine.arguments.contains("--debug"), !Paster.trusted || !AVCaptureAuthorization.granted {
            if !AVCaptureAuthorization.granted { AVCaptureAuthorization.request() }
            hub.show(.settings)
        }
        Log.write("Pladder started")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        hub.show(); return true
    }

    func applicationWillTerminate(_ n: Notification) { dictator.engine.stop() }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // The talking fish, as a template image so it follows the menu bar's light/dark tint.
        let fish = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Pladder")
        fish?.isTemplate = true
        fish?.accessibilityDescription = "Pladder"
        statusItem.button?.image = fish
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: dictator.engineReady ? L("Klar · hold %@ for at tale", Store.shared.hotkey.hint) : L("Motoren varmer op…"),
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Åbn Pladder"), action: #selector(openHub), keyEquivalent: "o").target = self
        menu.addItem(withTitle: L("Fortryd sidste diktering"), action: #selector(undoLast), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for e in Engine.allCases {
            let item = NSMenuItem(title: "\(e.title) — \(e.detail)", action: #selector(pickEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = e.rawValue
            item.state = Store.shared.engine == e ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Indstillinger…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: L("Afslut Pladder"), action: #selector(quit), keyEquivalent: "q").target = self
    }

    @objc func openHub() { hub.show(.dictations) }
    @objc func undoLast() {
        // The menu took focus from the field: give it back before looking for the text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.dictator.undoLast() }
    }
    @objc func openSettings() { hub.show(.settings) }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func pickEngine(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String { Store.shared.engineRaw = raw }
    }
}

/// `open Pladder.app --args --debug`, then e.g.
/// `osascript -l JavaScript -e 'ObjC.import("Foundation");$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("local.pladder.debug","phase:listening",$(),true)'`
/// Lets screenshots and end-to-end tests drive the same code paths without speaking.
enum DebugHooks {
    static func install(_ app: AppDelegate) {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.pladder.debug"), object: nil, queue: .main) { n in
            guard let cmd = n.object as? String else { return }
            Log.write("debug: \(cmd)")
            let d = app.dictator
            switch cmd {
            case "phase:listening", "phase:handsfree":
                d.levels = (0..<Dictator.barCount).map { i in Float(0.35 + 0.6 * abs(sin(Double(i) * 0.7))) }
                withAnimation(Motion.spring) { d.phase = .listening(handsFree: cmd == "phase:handsfree") }
            case "phase:english":
                d.levels = (0..<Dictator.barCount).map { i in Float(0.35 + 0.6 * abs(sin(Double(i) * 0.7))) }
                d.translate = true
                withAnimation(Motion.spring) { d.phase = .listening(handsFree: false) }
            case "phase:transcribing": withAnimation(Motion.spring) { d.phase = .transcribing }
            case "phase:done": d.flash(.done, for: 30)
            case "phase:copied": d.flash(.copied, for: 30)
            case "phase:message": d.flash(.message("Jeg hørte ikke noget"), for: 30)
            case "phase:idle": d.translate = false; withAnimation(Motion.spring) { d.phase = .idle }
            case "hub": app.hub.showQuietly(.dictations)
            case "hub:dictionary": app.hub.showQuietly(.dictionary)
            case "hub:settings": app.hub.showQuietly(.settings)
            case "hub:close": app.hub.close()
            case "seed":
                let now = Date()
                let demo: [(String, Double, Int, String)] = [
                    ("Kan du lige tjekke om deployet gik igennem og så merge PR'en til master bagefter.", 5.0, 1610, "Slack"),
                    ("Jeg har et meeting med teamet i morgen, så send mig lige en quick update på salget.", 5.9, 1720, "Mail"),
                    ("The conversion rate dropped last week, so let's run an A/B test on the product page.", 5.4, 1490, "Notion"),
                    ("Husk at opdatere onboarding flowet og sæt rabatkoden op inden weekenden.", 4.6, 1530, "Pladder-demo"),
                ]
                for (i, e) in demo.enumerated() {
                    Store.shared.add(Dictation(date: now.addingTimeInterval(Double(-i) * 4000 - (i > 1 ? 90000 : 0)),
                                               text: e.0, seconds: e.1, latencyMs: e.2, app: e.3 + "\u{200B}"))
                }
            case "unseed":
                for d in Store.shared.history where d.app?.hasSuffix("\u{200B}") == true { Store.shared.delete(d) }
            default:
                if cmd.hasPrefix("feed:") { feed(path: String(cmd.dropFirst(5)), d) }
                else if cmd.hasPrefix("feed-live:") { feed(path: String(cmd.dropFirst(10)), d, realtime: true) }
                else if cmd.hasPrefix("feed-en:") { feed(path: String(cmd.dropFirst(8)), d, translate: true) }
                else if cmd == "undo" { d.undoLast() }
            }
        }
    }

    /// Runs a 16 kHz mono 16-bit WAV through the real path: streamed into a session in 100 ms
    /// pieces (as fast as the engine keeps up, like live chunking), then delivered like a dictation.
    /// `feed:/a.wav` or `feed-en:/a.wav` (translate).
    static func feed(path: String, _ d: Dictator, translate: Bool = false, realtime: Bool = false) {
        guard let data = FileManager.default.contents(atPath: path), data.count > 44 else { return }
        let pcm = data.subdata(in: 44..<data.count)
        let store = Store.shared
        let field = FocusField.current()
        let s = DictationSession(engine: d.engine, choice: store.engine,
                                 context: store.useContext ? field?.before : nil, commands: store.voiceCommands)
        withAnimation(Motion.spring) { d.phase = .transcribing }
        Task {
            let step = 3200  // 100 ms
            var i = 0
            while i < pcm.count {
                s.append(pcm.subdata(in: i..<min(i + step, pcm.count)))
                i += step
                if realtime { try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            let released = Date()
            do {
                let out = try await s.finish(translate: translate)
                await MainActor.run {
                    // Test feeds only ever type into TextEdit: never into whatever happens to be in front.
                    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
                        Log.write("feed \(path): not typed, TextEdit is not in front · \(out.text)")
                        withAnimation(Motion.spring) { d.phase = .idle }
                        return
                    }
                    Log.write("feed \(path) → \(Int(Date().timeIntervalSince(released) * 1000)) ms after release, \(s.chunksSent) chunk(s): \(out.text)")
                    d.deliver(out, field: field, seconds: Double(pcm.count / 2) / 16000, releasedAt: released,
                              app: NSWorkspace.shared.frontmostApplication?.localizedName, chunks: s.chunksSent)
                }
            } catch { Log.write("feed failed: \(error)") }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
