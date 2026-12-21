import Foundation
import Security
#if canImport(StoreKit)
import StoreKit
#endif

/// Free plan limits for the keyboard: a free trial, then a number of Thai words a day,
/// unlimited once unlocked. With `enabled = false` nothing is limited.
///
/// How the keyboard knows about the unlock (any one is enough):
/// 1. its own StoreKit check (`refreshUnlocked`), remembered in the keyboard's defaults;
/// 2. the app's check, shared through the App Group (`SharedState`; iOS only lets the
///    keyboard read it while "Allow Full Access" is on).
/// Needs the in-app purchase `Gate.unlockProductID` (non-consumable) in App Store Connect.
///
/// The ways around a limit like this, and what stops each:
/// - deleting and reinstalling the app for a new trial: the record is also kept in the
///   Keychain (`GateVault`), which iOS keeps when an app is deleted. iOS only lets a keyboard
///   use the Keychain while "Allow Full Access" is on, so without it there is no free trial:
///   the daily allowance applies from the first day (a reinstall then gains nothing);
/// - setting the phone's clock back for a new trial or a new day: time never runs backwards
///   here (`lastSeen`), so an earlier date gets no new allowance;
/// - typing a whole message as one long "word": a long conversion counts as several words;
/// - turning Full Access off and on: the count lives in the keyboard's own storage either way.
struct Gate {
    static let enabled = true
    static let unlockProductID = "com.kenpeeranat.KaraokeThai.unlock"
    static let trialDays = FreePlan.trialDays
    static let dailyLimit = FreePlan.wordsPerDay
    /// People who downloaded the app while it was paid keep everything: set this to the first
    /// build number (CFBundleVersion) released as free. On iOS, AppTransaction.originalAppVersion
    /// is the build number of the first download, not the marketing version.
    static let firstFreeBuild = "8"

    /// Letters of typed sound that count as one word (ceil(letters / this), at least 1).
    static let lettersPerWord = 10

    private let defaults: UserDefaults
    private let clock: () -> Date
    private let active: Bool
    private let shared: Bool
    private let vault: GateVault?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init, active: Bool = Gate.enabled,
         shared: Bool = true, vault: GateVault? = KeychainVault()) {
        self.defaults = defaults
        self.clock = now
        self.active = active
        self.shared = shared
        self.vault = active ? vault : nil
    }

    // MARK: record (kept twice: the keyboard's defaults and the Keychain; the stricter one wins)

    private struct Record: Codable, Equatable {
        var firstUse: Date?
        var lastSeen: Date?
        var day: String?
        var count = 0
    }

    private func load() -> Record {
        var r = Record()
        r.firstUse = defaults.object(forKey: "gate.firstUse") as? Date
        r.lastSeen = defaults.object(forKey: "gate.lastSeen") as? Date
        r.day = defaults.string(forKey: "gate.day")
        r.count = defaults.integer(forKey: "gate.count")
        guard let data = vault?.read(), let v = try? JSONDecoder().decode(Record.self, from: data) else { return r }
        if let f = v.firstUse { r.firstUse = min(r.firstUse ?? f, f) }
        if let l = v.lastSeen { r.lastSeen = max(r.lastSeen ?? l, l) }
        if let d = v.day {
            if r.day == nil || d > r.day! { r.day = d; r.count = v.count }
            else if d == r.day { r.count = max(r.count, v.count) }
        }
        return r
    }

    private func save(_ r: Record) {
        defaults.set(r.firstUse, forKey: "gate.firstUse")
        defaults.set(r.lastSeen, forKey: "gate.lastSeen")
        defaults.set(r.day, forKey: "gate.day")
        defaults.set(r.count, forKey: "gate.count")
        if let data = try? JSONEncoder().encode(r) { vault?.write(data) }
    }

    /// The record brought up to now: the first use is set, time has not gone backwards, and
    /// the count belongs to today. Saved only when something changed.
    private func current() -> Record {
        let old = load()
        var r = old
        let t = max(clock(), r.lastSeen ?? .distantPast)
        if r.firstUse == nil { r.firstUse = t }
        // Saving the time on every call would write on every key; a step a minute is enough.
        if r.lastSeen == nil || t.timeIntervalSince(r.lastSeen!) >= 60 { r.lastSeen = t }
        let day = Self.dayKey(t)
        if r.day == nil || day > r.day! { r.day = day; r.count = 0 }
        if r != old { save(r) }
        return r
    }

    /// False when a Keychain was asked for but can't be used (Full Access is off): the record
    /// would not survive a reinstall, so the trial is not offered.
    private func trialAllowed(_ r: Record) -> Bool {
        guard let vault else { return true }
        if vault.read() != nil { return true }
        save(r) // nothing stored yet, or not reachable: try once and look again
        return vault.read() != nil
    }

    private func trial(_ r: Record) -> Bool {
        trialAllowed(r) && now(r).timeIntervalSince(r.firstUse ?? now(r)) < Double(Self.trialDays) * 86_400
    }

    /// The time the limits go by: the clock, but never earlier than a time already seen.
    private func now(_ r: Record) -> Date { max(clock(), r.lastSeen ?? .distantPast) }

    /// "2026-11-13": sorts in date order.
    private static func dayKey(_ t: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: t)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// The keyboard's own record (from `refreshUnlocked`), or the app's through the App Group.
    var unlocked: Bool {
        get { defaults.bool(forKey: "gate.unlocked") || (shared && SharedState.unlocked) }
        nonmutating set { defaults.set(newValue, forKey: "gate.unlocked") }
    }

    var inTrial: Bool {
        return trial(current())
    }

    var usedToday: Int { current().count }

    /// When the free week ends, or nil when there is none (unlocked, used up, or not allowed).
    var trialEnds: Date? {
        if !active || unlocked { return nil }
        let r = current()
        guard trial(r), let f = r.firstUse else { return nil }
        return f.addingTimeInterval(Double(Self.trialDays) * 86_400)
    }

    /// Words left today, or nil when there is no limit.
    var remainingToday: Int? {
        if !active || unlocked { return nil }
        let r = current()
        if trial(r) { return nil }
        return max(0, Self.dailyLimit - r.count)
    }

    /// Words the person may still type after the allowance runs out mid-sentence, so the
    /// limit never cuts a message in half. Ends at the first space or return with nothing
    /// waiting in the bar (the end of a Thai sentence), at most once a day.
    static let graceWords = 3

    /// The allowance ran out during a sentence today and that sentence hasn't ended yet.
    private var graceOpen: Bool {
        guard let day = defaults.string(forKey: "gate.graceDay") else { return false }
        return day == current().day && !defaults.bool(forKey: "gate.graceClosed")
    }

    /// May the keyboard type one more Thai word?
    var mayConvert: Bool {
        guard let left = remainingToday else { return true }
        if left > 0 { return true }
        return graceOpen && current().count < Self.dailyLimit + Self.graceWords
    }

    /// True while only the grace words are letting the person finish a sentence.
    var inGrace: Bool { remainingToday == 0 && mayConvert }

    /// Counts a conversion of `letters` typed letters (only while a limit applies): one word
    /// for every `lettersPerWord` letters, so a sentence typed in one go is not one word.
    /// Returns true when this word used up the day's allowance (grace starts now).
    @discardableResult
    func didConvert(letters: Int = 1) -> Bool {
        guard remainingToday != nil else { return false }
        var r = current()
        let before = r.count
        r.count += max(1, (letters + Self.lettersPerWord - 1) / Self.lettersPerWord)
        if before >= Self.dailyLimit { r.count = min(r.count, Self.dailyLimit + Self.graceWords) } // grace never grows past its cap
        save(r)
        guard before < Self.dailyLimit, r.count >= Self.dailyLimit else { return false }
        defaults.set(r.day, forKey: "gate.graceDay")
        defaults.set(false, forKey: "gate.graceClosed")
        return true
    }

    /// A sentence ended (space or return with nothing waiting): any grace is over for today.
    func endSentence() {
        if graceOpen { defaults.set(true, forKey: "gate.graceClosed") }
    }

    /// A short, true line for the bar about the free plan, or nil when there's nothing worth
    /// saying: the free week's last two days, then the last few words of the day.
    var nudge: String? {
        if !active || unlocked { return nil }
        if let end = trialEnds {
            let days = Int((end.timeIntervalSince(now(current())) / 86_400).rounded(.up))
            if days == 1 { return "วันสุดท้ายที่พิมพ์ได้ไม่จำกัด · Last day of unlimited.\nปลดล็อกได้ในแอป · Unlock in the Karaoke Thai app." }
            if days == 2 { return "พิมพ์ได้ไม่จำกัดอีก 2 วัน · 2 days of unlimited left.\nปลดล็อกได้ในแอป · Unlock in the Karaoke Thai app." }
            return nil
        }
        if let left = remainingToday, left == 5 || left == 1 {
            return "วันนี้เหลือคำฟรีอีก \(left) คำ · \(left) free word\(left == 1 ? "" : "s") left today.\nปลดล็อกได้ในแอป · Unlock in the Karaoke Thai app."
        }
        return nil
    }

    /// The free week's countdown is shown once a day, on the first keyboard open: true the
    /// first time it's asked on a given day.
    func takeDailyNudge() -> Bool {
        let day = current().day
        if defaults.string(forKey: "gate.nudgeDay") == day { return false }
        defaults.set(day, forKey: "gate.nudgeDay")
        return true
    }

    /// The app's test switch "act as not bought", copied while the keyboard can read the App
    /// Group (Full Access on) so it still holds after Full Access is turned off.
    var testIgnorePurchase: Bool {
        get { defaults.bool(forKey: "gate.test.ignorePurchase") }
        nonmutating set { defaults.set(newValue, forKey: "gate.test.ignorePurchase") }
    }

    /// Two short lines: the bar is about 330 points wide on the smallest iPhones.
    static let limitMessage = "หมดโควตาวันนี้ · Free words used up today.\nUnlock in the app. Already unlocked? Open the app."
    /// The same, with the price when the keyboard's own StoreKit lookup found it. That lookup
    /// working means the keyboard also sees a purchase by itself, so "already unlocked?" goes.
    var limitNotice: String {
        guard let price, !price.isEmpty else { return Self.limitMessage }
        return "หมดโควตาวันนี้ · Free words used up today.\nไม่จำกัดคำ \(price) จ่ายครั้งเดียว · ปลดล็อกในแอป"
    }

    /// The unlock's local price as the App Store shows it, remembered from the last lookup.
    var price: String? {
        get { defaults.string(forKey: "gate.price") }
        nonmutating set { defaults.set(newValue, forKey: "gate.price") }
    }
    /// The allowance ran out mid-sentence: the sentence can still be finished.
    static let graceMessage = "ครบ \(dailyLimit) คำแล้ว พิมพ์ต่อได้อีก \(graceWords) คำให้จบประโยค\nUp to \(graceWords) more words to finish this sentence."

    /// What the keyboard's own StoreKit check found. Only a refund turns the unlock off:
    /// when the keyboard simply can't see the purchase, a "no" would hide the app's "yes".
    func apply(owned: Bool, refunded: Bool) {
        if owned { unlocked = true; return }
        guard refunded else { return }
        unlocked = false
        if shared { SharedState.unlocked = false } // the app's copy, until the app is opened again
    }

    #if canImport(StoreKit)
    /// Looks up the purchase (or an original paid download) and remembers the answer.
    func refreshUnlocked() async {
        guard Self.enabled else { return }
        if testIgnorePurchase { apply(owned: false, refunded: true); return }
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == Self.unlockProductID, t.revocationDate == nil { owned = true }
        }
        // Downloaded while the app was paid (App Store downloads only: in TestFlight and the
        // sandbox originalAppVersion is always "1.0", which would unlock every tester).
        if !owned, case .verified(let app)? = try? await AppTransaction.shared, app.environment == .production {
            owned = app.originalAppVersion.compare(Self.firstFreeBuild, options: .numeric) == .orderedAscending
        }
        var refunded = false
        if !owned, case .verified(let t)? = await Transaction.latest(for: Self.unlockProductID) {
            refunded = t.revocationDate != nil
        }
        apply(owned: owned, refunded: refunded)
        if !owned, let p = try? await Product.products(for: [Self.unlockProductID]).first { price = p.displayPrice }
    }
    #endif
}

/// Where the limit's record is kept besides the keyboard's defaults.
protocol GateVault {
    func read() -> Data?
    func write(_ data: Data)
}

/// The Keychain: iOS keeps its items when the app is deleted, so a reinstall does not start a
/// new trial. If the Keychain can't be reached the defaults alone are used.
struct KeychainVault: GateVault {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.kenpeeranat.KaraokeThai.gate",
         kSecAttrAccount as String: "record"]
    }

    func read() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    func write(_ data: Data) {
        let change: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, change as CFDictionary) == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
