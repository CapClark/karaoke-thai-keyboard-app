// Dictionary search checks, run on the Mac:
//   swiftc -O DictTests/main.swift App/Dictionary.swift Keyboard/ThaiEngine.swift -o /tmp/dicttests
//   /tmp/dicttests App/dictionary.sqlite ../web/dict.mobile.txt
import Foundation

let a = CommandLine.arguments
let dict = ThaiDictionary(file: URL(fileURLWithPath: a[1]), wordList: URL(fileURLWithPath: a[2]))
var failed = 0, slowest = (0.0, "")

func check(_ ok: Bool, _ what: String) {
    if !ok { failed += 1; print("FAIL", what) }
}
func timed(_ q: String) async -> DictionaryResults {
    let t = Date(), r = await dict.search(q), ms = Date().timeIntervalSince(t) * 1000
    if ms > slowest.0 { slowest = (ms, q) }
    return r
}
func names(_ l: [Entry]) -> String { l.prefix(6).map(\.thai).joined(separator: " ") }

_ = await dict.search("a") // loads the engine

// By sound: the word is among the first few, whatever the spelling habit.
for (q, want) in [("hiu", "หิว"), ("kin", "กิน"), ("gin", "กิน"), ("krap", "ครับ"), ("krub", "ครับ"), ("khrap", "ครับ"),
                  ("sawatdee", "สวัสดี"), ("sawasdee", "สวัสดี"), ("aroi", "อร่อย"), ("khobkhun", "ขอบคุณ"),
                  ("khop khun", "ขอบคุณ"), ("laew", "แล้ว"), ("pen", "เป็น"), ("maiphet", "ไม่เผ็ด"), ("nam", "น้ำ"),
                  ("SAWATDEE", "สวัสดี"), ("rongrian", "โรงเรียน"), ("ma", "มา")] {
    let r = await timed(q)
    check(r.sound.prefix(4).contains { $0.thai == want }, "sound \(q): want \(want), got \(names(r.sound))")
}
// By meaning.
for (q, want) in [("dog", "หมา"), ("hungry", "หิว"), ("eat", "กิน"), ("love", "รัก"), ("water", "น้ำ"), ("house", "บ้าน"),
                  ("thank you", "ขอบคุณ"), ("to eat", "กิน"), ("beautiful", "สวย"), ("school", "โรงเรียน"), ("hello", "สวัสดี"),
                  ("go home", "กลับบ้าน"), ("don't know", "ไม่รู้"), ("delicious", "อร่อย"), ("hospital", "โรงพยาบาล"),
                  ("ice cream", "ไอศกรีม"), ("pen", "ปากกา"), ("Dog", "หมา")] {
    let r = await timed(q)
    check(r.english.prefix(5).contains { $0.thai == want }, "english \(q): want \(want), got \(names(r.english))")
}
// Half-typed English, and which group leads.
let hung = await timed("hungr"); check(hung.english.first?.thai == "หิว", "prefix hungr: \(names(hung.english))")
for q in ["thank y", "thank yo", "ice c", "go ho"] {
    let want = q.hasPrefix("thank") ? "ขอบคุณ" : q == "ice c" ? "ไอศกรีม" : "กลับบ้าน"
    let r = await timed(q); check(r.english.prefix(8).contains { $0.thai == want }, "half-typed \(q): \(names(r.english))")
}
let h = await timed("hungry"); check(h.englishFirst, "hungry leads with English")
let kin = await timed("kin"); check(!kin.englishFirst, "kin leads with sound")
// By Thai letters: the word itself first, then longer ones.
for q in ["หิว", "น้ำ", "กิน", "อย่า", "นะคะ", "หมา"] {
    let r = await timed(q)
    check(r.thai.first?.thai == q && r.sound.isEmpty && r.english.isEmpty, "thai \(q): \(names(r.thai))")
}
// Everyday meaning first.
for (w, rom) in [("ตาย", "tai"), ("กิน", "kin"), ("หิว", "hiu"), ("น้ำ", "nam")] {
    let e = await dict.entries([w]); check(e.first?.spelling == rom, "\(w) spelled \(e.first?.spelling ?? "-")")
}
let ma = await dict.entries(["มา"]); check(ma.first?.senses.first?.meaning.hasPrefix("come") == true, "มา means come")
// Junk doesn't break anything.
for q in ["", "   ", "'", "\"; DROP TABLE word", "😀", "%", "zzzzqqqq", "ๆ", "ก", String(repeating: "ka", count: 200), "a b c d e f g"] { _ = await timed(q) }
let nothing = await dict.search("😀"); check(nothing.isEmpty, "emoji finds nothing")
let missing = await ThaiDictionary(file: nil, wordList: nil).search("kin"); check(missing.isEmpty, "no file: empty, no crash")
let noEngine = await ThaiDictionary(file: URL(fileURLWithPath: a[1]), wordList: nil).search("kin")
check(noEngine.sound.contains { $0.thai == "กิน" }, "without the engine, sound keys still work")

print(failed == 0 ? "all dictionary checks passed" : "\(failed) failed", String(format: "slowest %.0f ms (%@)", slowest.0, String(slowest.1.prefix(20))))
exit(failed == 0 ? 0 : 1)
