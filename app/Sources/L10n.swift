import Foundation

/// The app's interface language. Danish is the source: every visible string in the code is written
/// in Danish and used as the key into Resources/Localization/<lang>.json. A missing translation
/// falls back to English, then to the Danish source. `app/Localization/check.py` fails the build
/// when a key is missing in any language.
enum UILanguage: String, CaseIterable, Identifiable {
    case system, da, en, sv, nb, de
    var id: String { rawValue }

    /// Each language names itself, so you can find yours whatever the app is set to.
    var title: String {
        switch self {
        case .system: return L("Automatisk (som macOS)")
        case .da: return "Dansk"
        case .en: return "English"
        case .sv: return "Svenska"
        case .nb: return "Norsk"
        case .de: return "Deutsch"
        }
    }

    /// The language actually used: the picked one, or the first of macOS's preferred languages we have.
    var resolved: UILanguage {
        guard self == .system else { return self }
        for code in Locale.preferredLanguages {
            let base = code.split(separator: "-").first.map(String.init) ?? code
            switch base {
            case "da": return .da
            case "en": return .en
            case "sv": return .sv
            case "nb", "no", "nn": return .nb
            case "de": return .de
            default: continue
            }
        }
        return .en
    }

    var locale: Locale {
        switch resolved {
        case .da, .system: return Locale(identifier: "da_DK")
        case .en: return Locale(identifier: "en_GB")
        case .sv: return Locale(identifier: "sv_SE")
        case .nb: return Locale(identifier: "nb_NO")
        case .de: return Locale(identifier: "de_DE")
        }
    }
}

enum Strings {
    private static var tables: [String: [String: String]] = [:]
    private static let lock = NSLock()

    static var current: UILanguage {
        UILanguage(rawValue: UserDefaults.standard.string(forKey: "uiLanguage") ?? "system")?.resolved ?? .en
    }

    static func table(_ lang: UILanguage) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let t = tables[lang.rawValue] { return t }
        var t: [String: String] = [:]
        if let url = Bundle.main.url(forResource: lang.rawValue, withExtension: "json", subdirectory: "Localization"),
           let data = try? Data(contentsOf: url),
           let d = try? JSONDecoder().decode([String: String].self, from: data) {
            t = d
        }
        tables[lang.rawValue] = t
        return t
    }

    static func lookup(_ key: String) -> String {
        let lang = current
        if lang == .da { return key }
        return table(lang)[key] ?? table(.en)[key] ?? key
    }
}

/// Localised text for a Danish source string.
func L(_ key: String) -> String { Strings.lookup(key) }

/// Localised text with `%@` placeholders, filled in order.
func L(_ key: String, _ args: CVarArg...) -> String { String(format: Strings.lookup(key), arguments: args) }
