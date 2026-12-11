import Foundation
import SwiftUI

/// Where Pladder keeps its files. The engine reads dictionary.json from the same folder.
enum Paths {
    static let support: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pladder", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static let history = support.appendingPathComponent("history.json")
    static let dictionary = support.appendingPathComponent("dictionary.json")
    static let log = support.appendingPathComponent("pladder.log")
    /// The Python engine folder (server.py + .venv): the `enginePath` default (install.sh sets it),
    /// else `engine/` next to Pladder.app in the repo, else ~/pladder/engine.
    static var engine: URL {
        if let p = UserDefaults.standard.string(forKey: "enginePath") { return URL(fileURLWithPath: p) }
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("engine")
        if FileManager.default.fileExists(atPath: sibling.appendingPathComponent("server.py").path) { return sibling }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("pladder/engine")
    }
}

enum Log {
    private static let q = DispatchQueue(label: "pladder.log")
    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        q.async {
            if let h = try? FileHandle(forWritingTo: Paths.log) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            } else {
                try? line.data(using: .utf8)!.write(to: Paths.log)
            }
        }
    }
}

struct Dictation: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var text: String
    var seconds: Double      // how long you spoke
    var latencyMs: Int       // key-up → text pasted
    var app: String?         // where it was pasted
    var words: Int { text.split(whereSeparator: { $0.isWhitespace }).count }
}

struct Replacement: Codable, Hashable, Identifiable {
    var from: String
    var to: String
    var id: String { from + "→" + to }
}

struct DictionaryFile: Codable {
    var words: [String]
    var replacements: [Replacement]
}

enum Engine: String, CaseIterable, Identifiable {
    case precise, fast
    var id: String { rawValue }
    var title: String { self == .precise ? L("Præcis") : L("Hurtig") }
    var detail: String {
        self == .precise ? L("Whisper large-v3 · dansk + engelsk · ca. 1,5 sek.") : L("Svale · dansk · ca. 0,2 sek. · færre tegn")
    }
}

enum HotkeyChoice: String, CaseIterable, Identifiable {
    case rightOption, fn
    var id: String { rawValue }
    var title: String { self == .rightOption ? L("Højre ⌥") : "Fn 🌐" }
    var hint: String { self == .rightOption ? L("højre ⌥") : "Fn" }
}

final class Store: ObservableObject {
    static let shared = Store()

    @Published var history: [Dictation] = []
    @Published var words: [String] = []
    @Published var replacements: [Replacement] = []

    @AppStorage("engine") var engineRaw = Engine.precise.rawValue
    @AppStorage("hotkey") var hotkeyRaw = HotkeyChoice.rightOption.rawValue
    @AppStorage("sounds") var sounds = true
    @AppStorage("useContext") var useContext = true      // read the text before the cursor
    @AppStorage("learn") var learn = true                // learn words from your corrections
    @AppStorage("voiceCommands") var voiceCommands = true
    @AppStorage("uiLanguage") var uiLanguageRaw = UILanguage.system.rawValue

    var engine: Engine { Engine(rawValue: engineRaw) ?? .precise }
    var hotkey: HotkeyChoice { HotkeyChoice(rawValue: hotkeyRaw) ?? .rightOption }

    private init() {
        if let d = try? Data(contentsOf: Paths.history),
           let h = try? JSONDecoder.iso.decode([Dictation].self, from: d) {
            history = h
        }
        loadDictionary()
    }

    func loadDictionary() {
        guard let d = try? Data(contentsOf: Paths.dictionary),
              let f = try? JSONDecoder().decode(DictionaryFile.self, from: d) else { return }
        words = f.words
        replacements = f.replacements
    }

    func saveDictionary() {
        let f = DictionaryFile(words: words, replacements: replacements)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? enc.encode(f) { try? d.write(to: Paths.dictionary, options: .atomic) }
    }

    func add(_ d: Dictation) {
        history.insert(d, at: 0)
        if let data = try? JSONEncoder.iso.encode(history) { try? data.write(to: Paths.history, options: .atomic) }
    }

    func delete(_ d: Dictation) {
        history.removeAll { $0.id == d.id }
        if let data = try? JSONEncoder.iso.encode(history) { try? data.write(to: Paths.history, options: .atomic) }
    }

    // Stats for the home screen
    var totalWords: Int { history.reduce(0) { $0 + $1.words } }
    var wordsPerMinute: Int {
        let secs = history.reduce(0) { $0 + $1.seconds }
        return secs > 5 ? Int(Double(totalWords) / secs * 60) : 0
    }
    /// Time saved versus typing at 40 words per minute.
    var minutesSaved: Int {
        let typing = Double(totalWords) / 40 * 60
        let speaking = history.reduce(0) { $0 + $1.seconds }
        return max(0, Int((typing - speaking) / 60))
    }
}

extension JSONDecoder {
    static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

extension JSONEncoder {
    static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
}
