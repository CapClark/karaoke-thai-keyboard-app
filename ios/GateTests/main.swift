// Free-plan limit logic (Keyboard/Gate.swift). Run:
//   swiftc Keyboard/Gate.swift Shared/SharedState.swift GateTests/main.swift -o /tmp/gatetest && /tmp/gatetest
import Foundation
func check(_ c: Bool, _ m: String) { print(c ? "ok  " : "FAIL", m); if !c { failed = true } }
var failed = false
let d = UserDefaults(suiteName: "gatetest")!; d.removePersistentDomain(forName: "gatetest")
var t = Date(timeIntervalSince1970: 1_800_000_000)
let off = Gate(defaults: d, now: { t }, active: false, shared: false, vault: nil)
check(off.mayConvert && off.remainingToday == nil, "switched off: no limit")
let g = Gate(defaults: d, now: { t }, active: true, shared: false, vault: nil)
check(g.inTrial && g.remainingToday == nil, "first day: trial, no limit")
t += 8 * 86_400
check(!g.inTrial && g.remainingToday == Gate.dailyLimit, "after trial: \(Gate.dailyLimit) a day")
for _ in 0..<Gate.dailyLimit { g.didConvert() }
g.endSentence() // grace words end with the sentence
check(!g.mayConvert && g.remainingToday == 0, "all used: blocked")
t += 86_400
check(g.mayConvert && g.remainingToday == Gate.dailyLimit, "next day: all again")
g.unlocked = true
check(g.mayConvert && g.remainingToday == nil, "unlocked: no limit")

// Ways around the limit.
final class MemoryVault: GateVault {
    var data: Data?
    func read() -> Data? { data }
    func write(_ d: Data) { data = d }
}
func fresh(_ name: String) -> UserDefaults { let u = UserDefaults(suiteName: name)!; u.removePersistentDomain(forName: name); return u }
let vault = MemoryVault()
var t2 = Date(timeIntervalSince1970: 1_800_000_000)
var d2 = fresh("gatetest2")
var g2 = Gate(defaults: d2, now: { t2 }, active: true, shared: false, vault: vault)
check(g2.inTrial, "new install: trial")
t2 += 8 * 86_400
check(g2.remainingToday == Gate.dailyLimit, "trial over")
for _ in 0..<Gate.dailyLimit { g2.didConvert() }
g2.endSentence() // grace words end with the sentence
check(!g2.mayConvert, "all used")

t2 -= 3 * 86_400
check(!g2.mayConvert && !g2.inTrial, "clock set back 3 days: still blocked, no trial")
t2 -= 30 * 86_400
check(!g2.mayConvert && !g2.inTrial, "clock set back before the install: still blocked, no trial")
t2 += 33 * 86_400

d2 = fresh("gatetest2") // app deleted and installed again: defaults gone, Keychain kept
g2 = Gate(defaults: d2, now: { t2 }, active: true, shared: false, vault: vault)
check(!g2.inTrial, "reinstall: no new trial")
check(!g2.mayConvert, "reinstall the same day: still blocked")
t2 += 86_400
check(g2.remainingToday == Gate.dailyLimit, "next real day: all again")

g2.didConvert(letters: 48)
check(g2.remainingToday == Gate.dailyLimit - 5, "48 letters in one go count as 5 words")
g2.didConvert(letters: 5)
check(g2.remainingToday == Gate.dailyLimit - 6, "a short word counts as 1")
for _ in 0..<Gate.dailyLimit { g2.didConvert(letters: 48) }
check(g2.remainingToday == 0 && !g2.mayConvert, "long conversions use the day up, never below 0")

let g3 = Gate(defaults: fresh("gatetest3"), now: { t2 }, active: true, shared: false, vault: nil)
check(g3.inTrial && g3.mayConvert, "no Keychain asked for: works from defaults alone")

struct LockedVault: GateVault { // Full Access off: the Keychain refuses
    func read() -> Data? { nil }
    func write(_ d: Data) {}
}
var d4 = fresh("gatetest4")
var g4 = Gate(defaults: d4, now: { t2 }, active: true, shared: false, vault: LockedVault())
check(!g4.inTrial && g4.remainingToday == Gate.dailyLimit, "Keychain unreachable: no trial, daily limit from the start")
for _ in 0..<Gate.dailyLimit { g4.didConvert() }
g4.endSentence() // grace words end with the sentence
check(!g4.mayConvert, "Keychain unreachable: blocked after the limit")
let v4 = MemoryVault()
g4 = Gate(defaults: d4, now: { t2 }, active: true, shared: false, vault: v4)
check(g4.inTrial && g4.mayConvert, "Full Access turned on: the trial applies")
g4 = Gate(defaults: d4, now: { t2 }, active: true, shared: false, vault: LockedVault())
check(!g4.mayConvert, "Full Access off again: back to today's count, still used up")
// The keyboard's own purchase check: a refund locks again, "can't see it" does not.
let d5 = fresh("gatetest5")
let g5 = Gate(defaults: d5, now: { t2 }, active: true, shared: false, vault: nil)
g5.apply(owned: true, refunded: false)
check(g5.unlocked, "purchase seen: unlocked")
g5.apply(owned: false, refunded: false)
check(g5.unlocked, "purchase not visible (no StoreKit answer): stays unlocked")
g5.apply(owned: false, refunded: true)
check(!g5.unlocked, "refunded: locked again")
check(Gate.limitMessage.split(separator: "\n").allSatisfy { $0.count <= 52 }, "limit message: short lines")
do {
    let d = UserDefaults(suiteName: "price-test")!; d.removePersistentDomain(forName: "price-test")
    let g = Gate(defaults: d, shared: false, vault: nil)
    check(g.limitNotice == Gate.limitMessage, "limit notice: no price, plain message")
    for p in ["฿99.00", "$2.99", "₭45,000", "US$2.99"] {
        g.price = p
        check(g.limitNotice.contains(p) && g.limitNotice.split(separator: "\n").allSatisfy { $0.count <= 52 }, "limit notice with \(p): price shown, short lines")
    }
}
check(Gate.graceMessage.split(separator: "\n").allSatisfy { $0.count <= 52 }, "grace message: short lines")
// Rating request (Shared/SharedState.swift: Usage, RatingAsk).
let ud = fresh("usagetest")
var tu = Date(timeIntervalSince1970: 1_800_000_000)
for _ in 0..<20 { Usage.noteWord(now: tu, in: ud) }
check(Usage.words(in: ud) == 20 && Usage.days(in: ud) == 1, "usage: 20 words, 1 day")
tu += 86_400; Usage.noteWord(now: tu, in: ud)
tu -= 5 * 86_400; Usage.noteWord(now: tu, in: ud)
check(Usage.days(in: ud) == 2, "usage: clock set back adds no day")
let n = Date(timeIntervalSince1970: 1_900_000_000)
check(!RatingAsk.isDue(words: 29, keyboardDays: 5, appDays: 9, lastAsked: nil, limitHitAt: nil, now: n), "rating: too few words")
check(!RatingAsk.isDue(words: 300, keyboardDays: 2, appDays: 9, lastAsked: nil, limitHitAt: nil, now: n), "rating: too few days")
check(RatingAsk.isDue(words: 30, keyboardDays: 3, appDays: 1, lastAsked: nil, limitHitAt: nil, now: n), "rating: real use, asks")
check(!RatingAsk.isDue(words: 30, keyboardDays: 3, appDays: 1, lastAsked: n - 59 * 86_400, limitHitAt: nil, now: n), "rating: asked 59 days ago, waits")
check(RatingAsk.isDue(words: 30, keyboardDays: 3, appDays: 1, lastAsked: n - 61 * 86_400, limitHitAt: nil, now: n), "rating: asked 61 days ago, asks")
check(!RatingAsk.isDue(words: 30, keyboardDays: 3, appDays: 1, lastAsked: nil, limitHitAt: n - 3_600, now: n), "rating: limit hit an hour ago, waits")
check(!RatingAsk.isDue(words: 0, keyboardDays: 0, appDays: 3, lastAsked: nil, limitHitAt: nil, now: n), "rating: no Full Access, 3 app days, waits")
check(RatingAsk.isDue(words: 0, keyboardDays: 0, appDays: 4, lastAsked: nil, limitHitAt: nil, now: n), "rating: no Full Access, 4 app days, asks")
// The free week's end, as reported to the app.
let td = UserDefaults(suiteName: "gatetest.trial")!; td.removePersistentDomain(forName: "gatetest.trial")
var tt = Date(timeIntervalSince1970: 1_800_000_000)
let tg = Gate(defaults: td, now: { tt }, active: true, shared: false, vault: nil)
let ends = tg.trialEnds
check(ends == tt.addingTimeInterval(7 * 86_400), "trialEnds: 7 days after first use")
tt += 8 * 86_400
check(tg.trialEnds == nil, "trialEnds: nil once the week is over")
check(Gate(defaults: td, now: { tt }, active: false, shared: false, vault: nil).trialEnds == nil, "trialEnds: nil when switched off")

// The keyboard's report: words left carry over only on the same day.
let rd = UserDefaults(suiteName: "gatetest.report")!; rd.removePersistentDomain(forName: "gatetest.report")
check(KeyboardReport.wordsLeft(now: n, in: rd) == nil && KeyboardReport.seenAt(in: rd) == nil, "report: nothing before the keyboard reports")
KeyboardReport.write(trialEnds: nil, wordsLeft: 12, now: n, in: rd)
check(KeyboardReport.seenAt(in: rd) == n, "report: seen time kept")
check(KeyboardReport.wordsLeft(now: n, in: rd) == 12, "report: same day, 12 left")
check(KeyboardReport.wordsLeft(now: n + 86_400, in: rd) == FreePlan.wordsPerDay, "report: next day, full allowance")
KeyboardReport.write(trialEnds: n + 86_400, wordsLeft: nil, now: n, in: rd)
check(KeyboardReport.wordsLeft(now: n, in: rd) == nil && KeyboardReport.trialEnds(in: rd) == n + 86_400, "report: free week, no daily count")

// Grace words: the allowance running out mid-sentence lets that sentence finish, once a day.
let gd = UserDefaults(suiteName: "gatetest.grace")!; gd.removePersistentDomain(forName: "gatetest.grace")
var gt = Date(timeIntervalSince1970: 1_900_000_000)
let gg = Gate(defaults: gd, now: { gt }, active: true, shared: false, vault: nil)
check(gg.inTrial && gg.nudge == nil, "free week starts: no nudge yet")
gt += 5.5 * 86_400
check(gg.nudge?.contains("2 days") == true, "nudge: 2 days of unlimited left")
check(gg.nudge!.split(separator: "\n").allSatisfy { $0.count <= 52 }, "nudge: short lines")
check(gg.takeDailyNudge() && !gg.takeDailyNudge(), "countdown: once a day")
gt += 1 * 86_400
check(gg.nudge?.contains("Last day") == true, "nudge: last day")
gt += 1 * 86_400
check(!gg.inTrial && gg.nudge == nil, "after trial, full allowance: no nudge")
for _ in 0..<(Gate.dailyLimit - 5) { gg.didConvert() }
check(gg.nudge?.contains("5 free words") == true, "nudge: 5 words left")
gg.didConvert()
check(gg.nudge == nil, "nudge: not at 4 left (only at 5 and 1)")
for _ in 0..<3 { gg.didConvert() }
check(gg.nudge?.contains("1 free word left") == true, "nudge: 1 word left, singular")
check(gg.didConvert() == true, "last word: allowance ran out")
check(gg.remainingToday == 0 && gg.mayConvert && gg.inGrace, "grace: sentence may finish")
check(gg.nudge == nil, "no nudge in grace")
for _ in 0..<Gate.graceWords { gg.didConvert() }
check(!gg.mayConvert, "grace: capped at \(Gate.graceWords) words")
gt += 86_400
check(gg.mayConvert && !gg.inGrace, "next day: allowance back")
for _ in 0..<Gate.dailyLimit { gg.didConvert() }
check(gg.inGrace, "grace again on a new day")
gg.endSentence()
check(!gg.mayConvert, "sentence ended: grace over")
check(gg.didConvert() == false, "past the limit: no second grace")
check(!gg.mayConvert, "still blocked after sentence end")
gg.unlocked = true
check(gg.nudge == nil && gg.mayConvert, "unlocked: no nudge, no limit")

exit(failed ? 1 : 0)
