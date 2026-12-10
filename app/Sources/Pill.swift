import AppKit
import SwiftUI

/// The glass pill at the bottom of the screen: invisible until you dictate.
final class PillController {
    private let panel: NSPanel
    private let dictator: Dictator
    private let hover = HoverState()
    private var timer: Timer?
    static let size = NSSize(width: 460, height: 150)

    init(dictator: Dictator) {
        self.dictator = dictator
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: PillView(dictator: dictator, hover: hover))
        host.sizingOptions = []
        panel.contentView = host
        place()
        panel.orderFrontRegardless()
        // Follow the screen you are working on, and track hover without needing key focus.
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
    }

    private func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func place() {
        let vf = screenUnderMouse().visibleFrame
        let origin = NSPoint(x: vf.midX - Self.size.width / 2, y: vf.minY + 2)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private func poll() {
        let idle: Bool = { if case .idle = dictator.phase { return true }; return false }()
        if idle { place() }  // follow the screen you're working on, while hidden
        // Hidden pill must never catch clicks meant for the app underneath.
        if panel.ignoresMouseEvents != idle { panel.ignoresMouseEvents = idle }
    }
}

final class HoverState: ObservableObject { @Published var on = false }


/// Minimal smoked-glass pill. Idle it is a small capsule; while you talk it grows a little
/// and shows a calm 7-bar voice meter; while writing, three dots.
struct PillView: View {
    @ObservedObject var dictator: Dictator
    @ObservedObject var hover: HoverState
    @ObservedObject var store = Store.shared
    @Namespace private var ns

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 6) {
                    if dictator.isHandsFree {
                        RoundGlassButton(symbol: "xmark", help: L("Annullér (Esc)")) { dictator.cancel(quiet: false) }
                            .glassEffectID("cancel", in: ns)
                    }
                    pill.glassEffectID("pill", in: ns)
                    if dictator.isHandsFree {
                        RoundGlassButton(symbol: "stop.fill", help: L("Færdig")) { dictator.finish() }
                            .glassEffectID("stop", in: ns)
                    }
                }
            }
            .padding(.bottom, 12)
            // Not dictating → not there. Grows up out of the screen edge when you start.
            .opacity(isIdle ? 0 : 1)
            .scaleEffect(isIdle ? 0.6 : 1, anchor: .bottom)
            .animation(Motion.spring, value: isIdle)
        }
        .frame(width: PillController.size.width, height: PillController.size.height)
        .environment(\.colorScheme, .dark)  // white ink on smoked glass, on any wallpaper
    }

    private var isIdle: Bool { if case .idle = dictator.phase { return true }; return false }

    @ViewBuilder private var pill: some View {
        ZStack { Color.clear; content }  // Color.clear: an empty view would draw no glass at all
            .frame(width: size.width, height: size.height)
            .contentShape(Capsule())
            .background(Capsule().fill(Color.black.opacity(0.78)))  // smoked body; the glass adds the lit rim
            .glassEffect(.clear.interactive(), in: .capsule)
            .onTapGesture { dictator.pillClicked() }
            .animation(Motion.spring, value: dictator.phase)
            .animation(Motion.spring, value: hover.on)
            .animation(Motion.spring, value: dictator.translate)
    }

    private var size: CGSize {
        switch dictator.phase {
        case .idle: return hover.on ? CGSize(width: 196, height: 26) : CGSize(width: 38, height: 8)
        case .listening: return CGSize(width: dictator.translate ? 92 : 64, height: 26)
        case .transcribing: return CGSize(width: 50, height: 26)
        case .done: return CGSize(width: 38, height: 26)
        case .copied: return CGSize(width: 268, height: 26)
        case .message(let m): return CGSize(width: min(340, CGFloat(m.count) * 6.6 + 32), height: 26)
        }
    }

    @ViewBuilder private var content: some View {
        switch dictator.phase {
        case .idle:
            if hover.on {
                Text(dictator.engineReady ? L("Hold %@ for at tale · eller klik", store.hotkey.hint) : L("Motoren varmer op…"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .transition(.opacity)
            }
        case .listening:
            HStack(spacing: 7) {
                VoiceMeter(level: CGFloat(dictator.levels.last ?? 0))
                if dictator.translate {
                    Text("EN")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 4).padding(.vertical, 1.5)
                        .background(Capsule().fill(.white.opacity(0.9)))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .transition(.opacity)
        case .transcribing:
            ThinkingDots().transition(.opacity)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .transition(.opacity)
        case .copied:
            Text(L("Giv Pladder adgang under Tilgængelighed"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9))
        case .message(let m):
            Text(m).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
        }
    }
}

struct RoundGlassButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .background(Circle().fill(Color.black.opacity(0.78)))
        .glassEffect(.clear.interactive(), in: .circle)
        .help(help)
        .transition(.scale(scale: 0.5).combined(with: .opacity))
    }
}

/// Seven thin bars, tallest in the middle. Height follows the live voice level through a
/// critically damped spring; a slow per-bar drift keeps it alive without flicker.
struct VoiceMeter: View {
    var level: CGFloat
    private let weights: [CGFloat] = [0.38, 0.62, 0.86, 1.0, 0.86, 0.62, 0.38]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: Motion.reduce)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<weights.count, id: \.self) { i in
                    let drift = 0.85 + 0.15 * sin(t * 5.2 + Double(i) * 1.3)
                    let v = min(1, level * 1.15) * weights[i] * CGFloat(drift)
                    Capsule()
                        .fill(.white)
                        .frame(width: 2, height: 3 + 11 * v)
                }
            }
            .animation(.spring(response: 0.18, dampingFraction: 1.0), value: level)
        }
    }
}

/// Three small dots with a travelling pulse: "writing".
struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let k = Motion.reduce ? 0.6 : (sin(t * 5 - Double(i) * 0.8) + 1) / 2
                    Circle()
                        .fill(.white)
                        .frame(width: 3.5, height: 3.5)
                        .opacity(0.35 + 0.65 * k)
                }
            }
        }
    }
}
