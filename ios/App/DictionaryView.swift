import AVFoundation
import SwiftUI
import UIKit

/// Saved and recently opened words, kept on this device only.
@MainActor
final class WordLists: ObservableObject {
    @Published private(set) var saved: [String]
    @Published private(set) var recent: [String]
    private static let savedKey = "dictionary.saved", recentKey = "dictionary.recent"
    private static let maxRecent = 20

    init() {
        saved = UserDefaults.standard.stringArray(forKey: Self.savedKey) ?? []
        recent = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
    }

    func isSaved(_ w: String) -> Bool { saved.contains(w) }

    func toggleSaved(_ w: String) {
        if saved.contains(w) { saved.removeAll { $0 == w } } else { saved.insert(w, at: 0) }
        UserDefaults.standard.set(saved, forKey: Self.savedKey)
    }

    func opened(_ w: String) {
        recent = Array(([w] + recent.filter { $0 != w }).prefix(Self.maxRecent))
        UserDefaults.standard.set(recent, forKey: Self.recentKey)
    }

    func clearRecent() {
        recent = []
        UserDefaults.standard.set(recent, forKey: Self.recentKey)
    }
}

/// Reads Thai aloud with the voice that comes with iOS (nothing goes online).
@MainActor
enum Speaker {
    private static let synth = AVSpeechSynthesizer()
    static let voice = AVSpeechSynthesisVoice(language: "th-TH")

    static func say(_ thai: String) {
        // Heard with the silent switch on too: the person tapped a speaker button.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: thai)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.85
        synth.speak(u)
    }
}

/// Look up a Thai word by sound, by Thai letters or by its English meaning.
struct DictionaryView: View {
    @StateObject private var lists = WordLists()
    @State private var query = ""
    @State private var results = DictionaryResults()
    @State private var searched = "" // what `results` belongs to
    @State private var savedEntries: [Entry] = []
    @State private var recentEntries: [Entry] = []
    @State private var allSounds = false
    @State private var searching = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            if trimmed.isEmpty {
                idle
            } else if !results.isEmpty {
                section("ตรงกับคำค้น · Matches", results.thai)
                if results.englishFirst {
                    section("ความหมายอังกฤษ · English meaning", results.english)
                    soundSection
                } else {
                    soundSection
                    section("ความหมายอังกฤษ · English meaning", results.english)
                }
            } else if searched == trimmed {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ไม่พบ “\(trimmed)”").font(.headline)
                    Text("Nothing found. Try another spelling, or fewer letters.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .navigationTitle("พจนานุกรม · Dictionary")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SearchBar(query: $query, active: $searching))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .scrollDismissesKeyboard(.immediately)
        .task { await ThaiDictionary.shared.warmUp() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            Task { await ThaiDictionary.shared.releaseEngine() }
        }
        .task(id: query) {
            let q = trimmed
            if q.isEmpty { results = DictionaryResults(); searched = ""; return }
            try? await Task.sleep(nanoseconds: 80_000_000) // skip lookups between fast keystrokes
            if Task.isCancelled { return }
            let r = await ThaiDictionary.shared.search(q)
            if Task.isCancelled { return }
            allSounds = false
            results = r
            searched = q
        }
        .task(id: lists.saved) { savedEntries = await ThaiDictionary.shared.entries(lists.saved) }
        .task(id: lists.recent) { recentEntries = await ThaiDictionary.shared.entries(lists.recent) }
    }

    // MARK: sections

    @ViewBuilder private var idle: some View {
        Section {
            hint("hiu", "ค้นตามเสียง", "By sound")
            hint("หิว", "ค้นด้วยตัวไทย", "In Thai letters")
            hint("hungry", "ค้นด้วยภาษาอังกฤษ", "By English meaning")
        } header: {
            Text("ลองค้นหา · Try")
        }
        section("คำที่บันทึก · Saved", savedEntries)
        if !recentEntries.isEmpty {
            Section {
                ForEach(recentEntries) { row($0) }
                Button("ล้างรายการ · Clear recent") { lists.clearRecent() }
            } header: {
                Text("ล่าสุด · Recent")
            }
        }
        Section {
        } footer: {
            DictionaryCredit()
        }
    }

    @ViewBuilder private func section(_ title: String, _ list: [Entry]) -> some View {
        if !list.isEmpty {
            Section(title) { ForEach(list) { row($0) } }
        }
    }

    /// Short at first when English meanings follow, so those aren't pushed out of sight.
    @ViewBuilder private var soundSection: some View {
        if !results.sound.isEmpty {
            let keep = results.englishExact && !results.englishFirst ? 2 : 4
            let short = !allSounds && !results.english.isEmpty && results.sound.count > keep + 1
            Section("ตามเสียง · Sounds like") {
                ForEach(short ? Array(results.sound.prefix(keep)) : results.sound) { row($0) }
                if short { Button("ดูเพิ่ม · Show \(results.sound.count - keep) more") { allSounds = true } }
            }
        }
    }

    private func row(_ e: Entry) -> some View {
        NavigationLink {
            WordView(entry: e, lists: lists)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(e.thai).font(.title3)
                    Text(e.spelling).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(e.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func hint(_ typed: String, _ thai: String, _ english: String) -> some View {
        Button { query = typed } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(thai).foregroundColor(.primary)
                    Text(english).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Text(typed).font(.body.weight(.medium))
            }
        }
    }
}

/// The search field, open and ready to type on iOS 17 and later.
private struct SearchBar: ViewModifier {
    @Binding var query: String
    @Binding var active: Bool
    @State private var opened = false

    func body(content: Content) -> some View {
        let place = SearchFieldPlacement.navigationBarDrawer(displayMode: .always)
        if #available(iOS 17.0, *) {
            content
                .searchable(text: $query, isPresented: $active, placement: place, prompt: "hiu, หิว, hungry")
                .onAppear { if !opened { opened = true; active = true } }
                .modifier(KeepBackButton())
        } else {
            content.searchable(text: $query, placement: place, prompt: "hiu, หิว, hungry")
        }
    }
}

/// Searching normally hides the title bar, which on iPad left no way back.
@available(iOS 17.0, *)
private struct KeepBackButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.1, *) { content.searchPresentationToolbarBehavior(.avoidHidingContent) } else { content }
    }
}

/// One word: how it's written, how it sounds and what it means.
struct WordView: View {
    let entry: Entry
    @ObservedObject var lists: WordLists
    @State private var copied = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.thai).font(.system(.largeTitle).weight(.semibold)).textSelection(.enabled)
                    if !entry.spelling.isEmpty { Text(entry.spelling).font(.title3).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 6)
                if Speaker.voice != nil {
                    Button { Speaker.say(entry.thai) } label: { Label("ฟังเสียง · Listen", systemImage: "speaker.wave.2") }
                }
                Button {
                    UIPasteboard.general.string = entry.thai
                    copied = true
                } label: {
                    Label(copied ? "คัดลอกแล้ว · Copied" : "คัดลอก · Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
            Section("ความหมาย · Meaning") {
                ForEach(Array(entry.senses.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading, spacing: 3) {
                        let tag = [s.kind, s.usage].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !tag.isEmpty { Text(tag).font(.caption).foregroundStyle(.secondary) }
                        Text(s.meaning).textSelection(.enabled)
                        if !s.classifiers.isEmpty {
                            Text("ลักษณนาม · Classifier: \(s.classifiers)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
            } footer: {
                DictionaryCredit()
            }
        }
        .navigationTitle(entry.thai)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { lists.toggleSaved(entry.thai) } label: {
                Image(systemName: lists.isSaved(entry.thai) ? "bookmark.fill" : "bookmark")
            }
            .accessibilityLabel(lists.isSaved(entry.thai) ? "Remove from saved" : "Save")
        }
        .onAppear { lists.opened(entry.thai) }
    }
}

/// The credit the source's licence (CC BY-SA 4.0) asks for.
struct DictionaryCredit: View {
    var body: some View {
        Text("Meanings from [VOLUBILIS](https://belisan-volubilis.blogspot.com/) by Belisan, adapted, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Works offline; your searches stay on this device.")
            .font(.footnote)
    }
}
