import AppKit
import ServiceManagement
import SwiftUI

enum Page: String, Hashable, CaseIterable {
    case dictations, dictionary, settings
    var title: String {
        switch self {
        case .dictations: return L("Diktater")
        case .dictionary: return L("Ordbog")
        case .settings: return L("Indstillinger")
        }
    }
    var symbol: String {
        switch self {
        case .dictations: return "waveform"
        case .dictionary: return "character.book.closed"
        case .settings: return "gearshape"
        }
    }
}

final class HubRouter: ObservableObject { @Published var page: Page = .dictations }

final class HubController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let dictator: Dictator
    let router = HubRouter()

    init(dictator: Dictator) { self.dictator = dictator }

    /// Debug/screenshot use: show without stealing keyboard focus.
    func showQuietly(_ page: Page) {
        show(page, activate: false)
    }

    func close() { window?.close() }

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show(_ page: Page? = nil, activate: Bool = true) {
        if let page { router.page = page }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Pladder"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbarStyle = .unified
            w.minSize = NSSize(width: 820, height: 560)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: HubView(dictator: dictator, router: router))
            w.center()
            w.setFrameAutosaveName("PladderHub")
            w.delegate = self
            window = w
        }
        guard activate else { window?.orderFrontRegardless(); return }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct HubView: View {
    @ObservedObject var dictator: Dictator
    @ObservedObject var router: HubRouter
    @ObservedObject var store = Store.shared

    // Re-built from scratch when you change the interface language, so every string follows.
    var body: some View { split.id(store.uiLanguageRaw) }

    private var split: some View {
        NavigationSplitView {
            List(selection: Binding(get: { router.page }, set: { if let p = $0 { router.page = p } })) {
                ForEach(Page.allCases, id: \.self) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) { EngineStatus(dictator: dictator).padding(12) }
        } detail: {
            ZStack {
                Backdrop()
                switch router.page {
                case .dictations: DictationsPage(dictator: dictator)
                case .dictionary: DictionaryPage()
                case .settings: SettingsPage(dictator: dictator)
                }
            }
        }
    }
}

/// A quiet colour wash behind the content so the glass has something to refract.
struct Backdrop: View {
    @Environment(\.colorScheme) var scheme
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(colors: [Color.accentColor.opacity(scheme == .dark ? 0.22 : 0.14), .clear],
                           center: .topTrailing, startRadius: 20, endRadius: 520)
            RadialGradient(colors: [Color.teal.opacity(scheme == .dark ? 0.16 : 0.10), .clear],
                           center: .bottomLeading, startRadius: 20, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

struct EngineStatus: View {
    @ObservedObject var dictator: Dictator
    @ObservedObject var store = Store.shared
    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dictator.engineReady ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(dictator.engineReady ? L("Klar · %@", store.engine.title) : L("Motoren varmer op…"))
                    .font(.system(size: 12, weight: .medium))
                Text(L("Hold %@ for at tale", store.hotkey.hint))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

// MARK: - Dictations

struct DictationsPage: View {
    @ObservedObject var dictator: Dictator
    @ObservedObject var store = Store.shared
    @State private var query = ""

    private var filtered: [Dictation] {
        query.isEmpty ? store.history : store.history.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private var grouped: [(String, [Dictation])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in
            let title: String
            if cal.isDateInToday(day) { title = L("I dag") }
            else if cal.isDateInYesterday(day) { title = L("I går") }
            else { title = day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Strings.current.locale)) }
            return (title, groups[day]!.sorted { $0.date > $1.date })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(greeting)
                        .font(.system(size: 30, weight: .semibold))
                        .tracking(-0.6)
                    Text(L("Hold %@ nede i et hvilket som helst tekstfelt, tal, og slip.", store.hotkey.hint))
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 14) {
                        StatCard(value: store.totalWords.formatted(.number.locale(Strings.current.locale)), label: L("ord dikteret"), symbol: "text.word.spacing")
                        StatCard(value: store.wordsPerMinute > 0 ? "\(store.wordsPerMinute)" : "–", label: L("ord i minuttet"), symbol: "speedometer")
                        StatCard(value: store.minutesSaved > 0 ? "\(store.minutesSaved) min" : "–", label: L("sparet mod at taste"), symbol: "hourglass")
                    }
                }
                if store.history.isEmpty {
                    EmptyHistory(hint: store.hotkey.hint)
                } else {
                    HStack {
                        Text(L("Historik")).font(.system(size: 17, weight: .semibold))
                        Spacer()
                        TextField(L("Søg"), text: $query)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .frame(width: 220)
                            .glassEffect(.regular, in: .capsule)
                    }
                    ForEach(grouped, id: \.0) { title, items in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title.uppercased())
                                .font(.system(size: 11, weight: .semibold)).tracking(0.6)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)
                            VStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { i, d in
                                    HistoryRow(item: d)
                                    if i < items.count - 1 { Divider().padding(.leading, 82) }
                                }
                            }
                            .background(.background.opacity(0.55), in: .rect(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator.opacity(0.5)))
                        }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 40)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let part = L(h < 5 ? "God nat" : h < 10 ? "Godmorgen" : h < 12 ? "God formiddag" : h < 18 ? "God eftermiddag" : "God aften")
        // `defaults write local.pladder.app displayName <name>` overrides; an empty value hides the name.
        let first = UserDefaults.standard.string(forKey: "displayName")
            ?? NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? part : "\(part), \(first)"
    }
}

struct StatCard: View {
    let value: String
    let label: String
    let symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .tracking(-0.5)
                .contentTransition(.numericText())
            Text(label).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

struct HistoryRow: View {
    let item: Dictation
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(item.date.formatted(.dateTime.hour().minute().locale(Strings.current.locale)))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .leading)
            Text(item.text)
                .font(.system(size: 14))
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if hovering {
                    Text(meta).font(.system(size: 11)).foregroundStyle(.tertiary)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.text, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 14)
                    }
                    .buttonStyle(.borderless)
                    .help(L("Kopiér"))
                    Button { Store.shared.delete(item) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help(L("Slet"))
                } else if let app = item.app {
                    Text(app).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 120, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(hovering ? Color.primary.opacity(0.04) : .clear)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }

    private var meta: String {
        let secs = (Double(item.latencyMs) / 1000).formatted(.number.precision(.fractionLength(1)).locale(Strings.current.locale))
        return L("%@ ord · %@ s", "\(item.words)", secs)
    }
}

struct EmptyHistory: View {
    let hint: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.secondary)
                .symbolEffect(.variableColor.iterative, options: .repeat(.continuous))
            Text(L("Ingen diktater endnu")).font(.system(size: 17, weight: .semibold))
            Text(L("Stil markøren i et tekstfelt, hold %@ nede og begynd at tale.\nSlip tasten, så står teksten der.", hint))
                .font(.system(size: 13.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

// MARK: - Dictionary

struct DictionaryPage: View {
    @ObservedObject var store = Store.shared
    @State private var newWord = ""
    @State private var from = ""
    @State private var to = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Ordbog")).font(.system(size: 30, weight: .semibold)).tracking(-0.6)
                    Text(L("Navne og fagord Pladder skal kende, og rettelser den altid laver."))
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(L("Dine ord"), detail: L("Staves præcis sådan, når Pladder hører dem."))
                    GlassEffectContainer(spacing: 8) {
                        FlowLayout(spacing: 8) {
                            ForEach(store.words, id: \.self) { w in
                                WordChip(word: w) {
                                    store.words.removeAll { $0 == w }
                                    store.saveDictionary()
                                }
                            }
                            TextField(L("Tilføj ord…"), text: $newWord)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .frame(width: 130)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .glassEffect(.regular.tint(Color.accentColor.opacity(0.12)), in: .capsule)
                                .onSubmit(addWord)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(L("Rettelser"), detail: L("Når Pladder skriver det til venstre, bliver det til det til højre."))
                    VStack(spacing: 0) {
                        ForEach(store.replacements) { r in
                            HStack(spacing: 14) {
                                Text(r.from).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                                Text(r.to).frame(maxWidth: .infinity, alignment: .leading)
                                Button {
                                    store.replacements.removeAll { $0 == r }
                                    store.saveDictionary()
                                } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                            }
                            .font(.system(size: 14))
                            .padding(.horizontal, 16).padding(.vertical, 11)
                            Divider().padding(.leading, 16)
                        }
                        HStack(spacing: 14) {
                            TextField(L("Skrevet som…"), text: $from).textFieldStyle(.plain)
                            Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                            TextField(L("Skal være…"), text: $to).textFieldStyle(.plain).onSubmit(addReplacement)
                            Button(L("Tilføj"), action: addReplacement)
                                .buttonStyle(.glass)
                                .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .font(.system(size: 14))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                    .background(.background.opacity(0.55), in: .rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator.opacity(0.5)))
                }
            }
            .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 40)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { store.loadDictionary() }
    }

    private func addWord() {
        let w = newWord.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, !store.words.contains(w) else { newWord = ""; return }
        withAnimation(Motion.spring) { store.words.append(w) }
        store.saveDictionary()
        newWord = ""
    }

    private func addReplacement() {
        let f = from.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return }
        store.replacements.append(Replacement(from: f, to: to.trimmingCharacters(in: .whitespaces)))
        store.saveDictionary()
        from = ""; to = ""
    }
}

struct SectionTitle: View {
    let title: String
    let detail: String
    init(_ title: String, detail: String) { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

struct WordChip: View {
    let word: String
    let remove: () -> Void
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 6) {
            Text(word).font(.system(size: 13, weight: .medium))
            if hovering {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .glassEffect(.regular.interactive(), in: .capsule)
        .onHover { h in withAnimation(Motion.spring) { hovering = h } }
    }
}

/// Wraps children onto new lines like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Settings

struct SettingsPage: View {
    @ObservedObject var dictator: Dictator
    @ObservedObject var store = Store.shared
    @State private var axTrusted = Paster.trusted
    @State private var micStatus = AVCaptureAuthorization.status
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
            } header: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Indstillinger")).font(.system(size: 30, weight: .semibold)).tracking(-0.6)
                        .foregroundStyle(.primary)
                    Text(L("Tast, motor, sprog, smarte funktioner og tilladelser.")).font(.system(size: 14, weight: .regular)).foregroundStyle(.secondary)
                }
                .textCase(nil)
                .padding(.top, 18).padding(.bottom, 4)
            }
            Section {
                Picker(L("Tast"), selection: $store.hotkeyRaw) {
                    ForEach(HotkeyChoice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: store.hotkeyRaw) { dictator.hotkey.install() }
            } header: {
                Text(L("Genvej"))
            } footer: {
                Text(store.hotkey == .fn
                     ? L("Fn kræver, at 🌐-tasten er sat til “Gør ingenting” under Systemindstillinger → Tastatur.")
                     : L("Hold for at tale · dobbelttryk for håndfri · Esc annullerer."))
                    .foregroundStyle(.secondary)
            }

            Section(L("Motor")) {
                Picker(L("Motor"), selection: $store.engineRaw) {
                    ForEach(Engine.allCases) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title)
                            Text(e.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(e.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            Section {
                Toggle(isOn: $store.useContext) {
                    SettingLabel(L("Brug teksten omkring markøren"),
                                 L("Pladder læser det, der står før markøren, så navne og stavning passer, og sætter selv mellemrum og stort/lille bogstav."))
                }
                Toggle(isOn: $store.learn) {
                    SettingLabel(L("Lær af mine rettelser"),
                                 L("Retter du et ord lige efter en diktering, kommer det i Ordbogen. Retter du det samme to gange, bliver det en fast rettelse."))
                }
                Toggle(isOn: $store.voiceCommands) {
                    SettingLabel(L("Talekommandoer"),
                                 L("Sig “ny linje”, “nyt afsnit”, “punktum”, “komma”, “spørgsmålstegn”, “udråbstegn” eller “kolon”. Sig “slet det” for at fjerne det sidste, du dikterede."))
                }
                HStack(alignment: .firstTextBaseline) {
                    SettingLabel(L("Skriv på engelsk"), L("Hold ⇧ sammen med %@, mens du taler, så skriver Pladder det på engelsk.", store.hotkey.hint))
                    Spacer()
                    Text(dictator.canTranslate ? L("Klar") : L("Ikke installeret"))
                        .font(.callout).foregroundStyle(dictator.canTranslate ? .green : .secondary)
                }
            } header: {
                Text(L("Smart"))
            } footer: {
                Text(dictator.canTranslate ? L("Alt sker på din Mac. Intet sendes nogen steder hen.")
                     : L("Engelsk kræver en ekstra model (0,9 GB): kør ./install.sh --translate. Alt sker på din Mac."))
                    .foregroundStyle(.secondary)
            }

            Section(L("Generelt")) {
                Picker(L("Sprog"), selection: $store.uiLanguageRaw) {
                    ForEach(UILanguage.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(L("Lyde ved start og stop"), isOn: $store.sounds)
                Toggle(L("Start Pladder ved login"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) {
                        do {
                            if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch { Log.write("login item: \(error)") }
                    }
            }

            Section(L("Tilladelser")) {
                PermissionRow(title: L("Mikrofon"), detail: L("Så Pladder kan høre dig."), ok: micStatus == .authorized) {
                    if micStatus == .notDetermined { AVCaptureAuthorization.request() }
                    else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }
                }
                PermissionRow(title: L("Tilgængelighed"), detail: L("Så tasten virker overalt, og teksten kan sættes ind."), ok: axTrusted) {
                    Paster.askForAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .onReceive(poll) { _ in
            axTrusted = Paster.trusted
            micStatus = AVCaptureAuthorization.status
        }
    }
}

struct SettingLabel: View {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String) { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let ok: Bool
    let fix: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if ok {
                Label(L("Givet"), systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.green)
            } else {
                Button(L("Giv adgang"), action: fix).buttonStyle(.glassProminent)
            }
        }
    }
}
