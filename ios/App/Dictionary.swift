import Foundation
import SQLite3

/// One Thai word and its English meanings (dictionary.sqlite, made by tools/build_dictionary.py).
struct Entry: Identifiable, Hashable {
    struct Sense: Hashable {
        let kind: String      // "noun"
        let meaning: String   // "dog; hound"
        let usage: String     // "informal", or empty
        let classifiers: String
    }
    let id: Int               // 1 is the most used word
    let thai: String
    let spelling: String
    let senses: [Sense]

    /// The first two senses on one line, nothing said twice.
    var summary: String {
        var seen = Set<String>()
        return senses.prefix(2).flatMap { $0.meaning.components(separatedBy: "; ") }
            .filter { seen.insert($0.lowercased()).inserted }.joined(separator: "; ")
    }
}

/// Matches by sound and matches by English meaning are kept apart: "pen" is both เป็น and a pen.
struct DictionaryResults: Equatable {
    var thai: [Entry] = []    // the query was Thai letters
    var sound: [Entry] = []
    var english: [Entry] = []
    var englishExact = false  // some meaning is exactly what was typed
    var englishFirst = false
    var isEmpty: Bool { thai.isEmpty && sound.isEmpty && english.isEmpty }
}

/// The offline dictionary. Searches run on this actor, off the main thread.
actor ThaiDictionary {
    static let shared = ThaiDictionary(
        file: Bundle.main.url(forResource: "dictionary", withExtension: "sqlite"),
        // The keyboard's own word list, read from inside the app so it ships only once.
        wordList: Bundle.main.builtInPlugInsURL?.appendingPathComponent("ThaiPinyinKeyboard.appex/dict.mobile.txt"))

    private let file: URL?
    private let wordList: URL?
    private var db: OpaquePointer?
    private var engine: ThaiEngine?
    private var engineTried = false

    init(file: URL?, wordList: URL?) {
        self.file = file
        self.wordList = wordList
    }

    deinit { sqlite3_close(db) }

    func search(_ text: String) -> DictionaryResults {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = DictionaryResults()
        guard !q.isEmpty, open() else { return out }
        if q.unicodeScalars.contains(where: { (0x0E00...0x0E7F).contains($0.value) }) {
            out.thai = thaiMatches(q)
            return out
        }
        let sound = soundMatches(q)
        let english = englishMatches(q)
        out.sound = sound.list
        out.english = english.list
        out.englishExact = english.exact
        out.englishFirst = english.exact && !sound.exact
        return out
    }

    /// Entries for saved and recent words, in the order given.
    func entries(_ words: [String]) -> [Entry] {
        guard open() else { return [] }
        return words.compactMap { rows("SELECT id,thai,rom,senses FROM word WHERE thai=?", [.text($0)]).first }
    }

    /// Loads the engine ahead of the first search.
    func warmUp() { _ = open(); _ = loadedEngine() }

    /// The engine takes about 26 MB: dropped when iOS is short of memory, loaded again when needed.
    func releaseEngine() { engine = nil; engineTried = false }

    // MARK: Thai letters

    private func thaiMatches(_ q: String) -> [Entry] {
        let start = rows("SELECT id,thai,rom,senses FROM word WHERE thai>=? AND thai<? ORDER BY thai<>?, id LIMIT 60",
                         [.text(q), .text(q + "\u{10FFFF}"), .text(q)])
        guard start.count < 40, q.unicodeScalars.count >= 2 else { return start }
        let seen = Set(start.map(\.id))
        return start + rows("SELECT id,thai,rom,senses FROM word WHERE instr(thai,?)>1 ORDER BY id LIMIT 40", [.text(q)])
            .filter { !seen.contains($0.id) }
    }

    // MARK: sound

    private func soundMatches(_ q: String) -> (list: [Entry], exact: Bool) {
        let letters = ThaiEngine.letters(q)
        guard !letters.isEmpty else { return ([], false) }
        let key = ThaiEngine.tokenize(bytes: letters).key
        var list: [Entry] = [], seen = Set<Int>()
        func add(_ found: [Entry]) { for e in found where seen.insert(e.id).inserted { list.append(e) } }

        // The keyboard's guesses first: they know the habits ("gin", "krub") the sound key doesn't.
        if let engine = loadedEngine() {
            let guesses = engine.candidates(String(decoding: letters, as: UTF8.self), limit: 12)
                .filter { $0.consume == letters.count && $0.tier <= 1 }
            add(entries(guesses.map(\.text)))
        }
        let same = key.isEmpty ? [] : rows("SELECT id,thai,rom,senses FROM word WHERE key=? ORDER BY id LIMIT 25", [.text(key)])
        let exact = same.first.map { $0.id <= 30_000 } ?? false
        add(same)
        if key.utf8.count >= 2 && letters.count >= 3 {
            add(rows("SELECT id,thai,rom,senses FROM word WHERE key>? AND key<? ORDER BY id LIMIT 25",
                     [.text(key), .text(key + "\u{10FFFF}")]))
        }
        return (Array(list.prefix(40)), exact)
    }

    private func loadedEngine() -> ThaiEngine? {
        if !engineTried {
            engineTried = true
            if let wordList {
                let e = ThaiEngine()
                if (try? e.load(contentsOf: wordList)) != nil { engine = e }
            }
        }
        return engine
    }

    // MARK: English

    private static let skipped: Set<String> = ["a", "an", "the", "to", "of", "in", "on", "at", "or", "and",
                                               "be", "is", "are", "for", "with", "by", "from", "as"]

    /// Lower-case words, the way tools/build_dictionary.py splits meanings.
    static func tokens(_ s: String) -> [String] {
        let plain = s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
        return plain.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    }

    private func englishMatches(_ q: String) -> (list: [Entry], exact: Bool) {
        let all = Self.tokens(q)
        var toks = all.filter { !Self.skipped.contains($0) }
        if toks.isEmpty { toks = all }
        toks = Array(toks.prefix(5))
        guard let last = toks.last else { return ([], false) }

        // Whole words must all appear; the last one may still be half typed.
        var sql = "SELECT id,thai,rom,senses FROM word JOIN (SELECT e0.id AS wid, MAX(e0.score + CASE WHEN e0.tok=? THEN 40 ELSE 0 END)"
        var args: [Arg] = [.text(last)]
        for i in toks.indices.dropLast() { sql += "+MAX(e\(i + 1).score)" }
        sql += " AS s FROM eng e0"
        for (i, t) in toks.dropLast().enumerated() {
            sql += " JOIN eng e\(i + 1) ON e\(i + 1).id=e0.id AND e\(i + 1).tok=?"
            args.append(.text(t))
        }
        // One or two letters alone match too much; after another word ("thank y") they narrow it.
        if last.count >= 3 || toks.count > 1 {
            sql += " WHERE e0.tok>=? AND e0.tok<?"
            args += [.text(last), .text(last + "\u{10FFFF}")]
        } else {
            sql += " WHERE e0.tok=?"
            args.append(.text(last))
        }
        sql += " GROUP BY e0.id ORDER BY s DESC, wid LIMIT 60) ON id=wid ORDER BY s DESC, id"
        let found = rows(sql, args)

        // A meaning that is exactly the phrase typed goes first.
        let hit = found.filter { Self.means($0, toks) }
        guard toks.count > 1 else { return (found, !hit.isEmpty) }
        let ids = Set(hit.map(\.id))
        return (hit + found.filter { !ids.contains($0.id) }, !hit.isEmpty)
    }

    private static func means(_ e: Entry, _ toks: [String]) -> Bool {
        e.senses.contains { s in
            s.meaning.components(separatedBy: "; ").contains { tokens($0).filter { !skipped.contains($0) } == toks }
        }
    }

    // MARK: SQLite

    private enum Arg { case text(String) }

    private func open() -> Bool {
        if db != nil { return true }
        guard let file else { return false }
        if sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
        }
        return db != nil
    }

    private func rows(_ sql: String, _ args: [Arg]) -> [Entry] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self) // SQLITE_TRANSIENT
        for (i, a) in args.enumerated() {
            if case .text(let s) = a { sqlite3_bind_text(st, Int32(i + 1), s, -1, copy) }
        }
        func str(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
        var out: [Entry] = []
        while sqlite3_step(st) == SQLITE_ROW {
            let senses = str(3).split(separator: "\n").map { line -> Entry.Sense in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                func at(_ i: Int) -> String { i < f.count ? f[i] : "" }
                return Entry.Sense(kind: at(0), meaning: at(1), usage: at(2), classifiers: at(3))
            }
            out.append(Entry(id: Int(sqlite3_column_int64(st, 0)), thai: str(1), spelling: str(2), senses: senses))
        }
        return out
    }
}
