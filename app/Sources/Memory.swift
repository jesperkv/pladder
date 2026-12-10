import AppKit

/// Remembers the last thing Pladder typed, so it can be undone ("slet det", or the menu),
/// and watches what you change in it afterwards so Pladder learns your words.
final class Memory {
    static let shared = Memory()

    private struct Insertion {
        let field: FocusField?    // nil: the app doesn't expose its text (no undo, no learning)
        let start: Int            // UTF-16 offset where the text begins
        let text: String
        let lengthAfter: Int      // field length right after typing
        let date: Date
        var learned = false
    }

    private var last: Insertion?
    private var checks: [DispatchWorkItem] = []
    var onLearned: ((String) -> Void)?

    // MARK: remember

    /// Call right after typing `text` into `before` (the field as it was before typing).
    func remember(_ text: String, before: FocusField?) {
        checkForEdits()  // the previous dictation gets a last look before it's forgotten
        checks.forEach { $0.cancel() }
        checks = []
        // Let the app process the keystrokes, then read the field back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            let after = before?.reread()
            let len = (text as NSString).length
            if let after, after.caret >= len, after.substring(after.caret - len, len) == text {
                self.last = Insertion(field: after, start: after.caret - len, text: text, lengthAfter: after.length, date: Date())
            } else {
                self.last = Insertion(field: nil, start: 0, text: text, lengthAfter: 0, date: Date())
            }
            guard Store.shared.learn, self.last?.field != nil else { return }
            for delay in [5.0, 15.0, 45.0] {
                let w = DispatchWorkItem { [weak self] in self?.checkForEdits() }
                self.checks.append(w)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
            }
        }
    }

    // MARK: undo

    enum UndoResult { case done, nothing, notHere }

    /// Removes the last dictation, but only if it's still there untouched in the field you're in.
    func undo() -> UndoResult {
        guard let ins = last else { return .nothing }
        guard let stored = ins.field, let now = FocusField.current(), now.isSameField(as: stored) else { return .notHere }
        let len = (ins.text as NSString).length
        guard now.substring(ins.start, len) == ins.text, now.select(ins.start, len) else { return .notHere }
        Paster.deleteBackward()
        last = nil
        checks.forEach { $0.cancel() }
        return .done
    }

    // MARK: learning

    /// Compares what Pladder typed with what's there now. A word you corrected (1–3 per dictation,
    /// close enough to be the same word) goes into your dictionary; the second time you make the
    /// same correction it becomes a fixed replacement.
    func checkForEdits() {
        guard Store.shared.learn, var ins = last, !ins.learned, let field = ins.field?.reread() else { return }
        let delta = field.length - ins.lengthAfter
        let regionLen = (ins.text as NSString).length + delta
        guard regionLen > 0, let region = field.substring(ins.start, regionLen), region != ins.text else { return }
        let pairs = Self.corrections(from: ins.text, to: region)
        guard !pairs.isEmpty else { return }
        ins.learned = true
        last = ins
        for (wrong, right) in pairs { learn(wrong: wrong, right: right) }
    }

    static func corrections(from old: String, to new: String) -> [(String, String)] {
        let a = old.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let b = new.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard a.count == b.count, !a.isEmpty else { return [] }  // rewrites and additions aren't corrections
        var out: [(String, String)] = []
        for (x, y) in zip(a, b) {
            let cx = x.trimmingCharacters(in: .punctuationCharacters), cy = y.trimmingCharacters(in: .punctuationCharacters)
            guard !cx.isEmpty, !cy.isEmpty, cx != cy else { continue }
            if cx.lowercased() == cy.lowercased() || similarity(cx.lowercased(), cy.lowercased()) >= 0.45 { out.append((cx, cy)) }
        }
        return out.count <= 3 ? out : []
    }

    private func learn(wrong: String, right: String) {
        let store = Store.shared
        if !store.words.contains(where: { $0.lowercased() == right.lowercased() }) {
            store.words.append(right)
        }
        let key = wrong.lowercased() + "→" + right
        var counts = UserDefaults.standard.dictionary(forKey: "corrections") as? [String: Int] ?? [:]
        counts[key, default: 0] += 1
        UserDefaults.standard.set(counts, forKey: "corrections")
        if counts[key]! >= 2, wrong.lowercased() != right.lowercased(),
           !store.replacements.contains(where: { $0.from.lowercased() == wrong.lowercased() }) {
            store.replacements.append(Replacement(from: wrong, to: right))
        }
        store.saveDictionary()
        Log.write("learned \(wrong) → \(right)")
        onLearned?(right)
    }

    /// 1 − normalised Levenshtein distance.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return 0 }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }
}
