import Foundation

public enum DictionarySource: String, Codable, Sendable {
    case manual
    case auto
}

/// The personal dictionary: terms (spelling hints fed to the cleanup prompt) and
/// explicit wrong→right rules (enforced deterministically post-model).
/// UserDefaults-backed — entries are small and this keeps v1 dependency-free.
/// `DictionarySync` keeps it the same on every device on the iCloud account.
///
/// One entry per word. A word can be heard several ways; each heard form is
/// one pair with the word, and no pair appears twice (case-insensitively).
public struct DictionaryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The correct term ("Kubernetes", "Ammaar", "gRPC"). 1–60 chars.
    public var term: String
    /// What the speech model hears instead, as the user typed it ("cooper
    /// netties"). Each one is a wrong→right rule.
    public var misspellings: [String]
    /// Transcript wordings the user replaced with `term`, learned from fixes.
    /// Informational only; never replacement rules.
    public var learnedFrom: [String]
    public var starred: Bool
    public var createdAt: Date
    public var source: DictionarySource {
        didSet { unknownSource = nil }
    }
    /// A `source` written by a newer build, kept as written: the entry
    /// reads as `.manual` here, and saving it must not change the value
    /// for the newer build. Part of equality, so sync sees it.
    private var unknownSource: String?
    /// Last change on any device. Sync keeps the newer copy of an entry.
    public var updatedAt: Date

    public init(
        term: String,
        misspellings: [String] = [],
        learnedFrom: [String] = [],
        starred: Bool = false,
        source: DictionarySource = .manual
    ) {
        self.id = UUID()
        self.term = term
        self.misspellings = misspellings
        self.learnedFrom = learnedFrom
        self.starred = starred
        self.createdAt = Date()
        self.source = source
        self.updatedAt = createdAt
    }

    /// Every way the word is heard, typed forms first.
    public var heardAs: [String] { misspellings + learnedFrom }

    /// Whether `form` is already one of the word's heard forms.
    public func hears(_ form: String) -> Bool {
        heardAs.contains { $0.lowercased() == form.lowercased() }
    }

    /// Adds the forms it doesn't have. A typed form it had only learned
    /// becomes typed; a learned form spelled as the word itself is skipped.
    mutating func take(typed: [String], learned: [String]) {
        for form in typed where !form.isEmpty && !misspellings.contains(where: { $0.lowercased() == form.lowercased() }) {
            learnedFrom.removeAll { $0.lowercased() == form.lowercased() }
            misspellings.append(form)
        }
        for form in learned where !form.isEmpty && !hears(form) && form.lowercased() != term.lowercased() {
            learnedFrom.append(form)
        }
    }

    /// `misspelling` and `learnedFrom` hold the first of each list for builds
    /// from before the lists, which read only those.
    private enum CodingKeys: String, CodingKey {
        case id, term, misspelling, misspellings, learnedFrom, learnedFromList, starred, createdAt, source, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        term = try container.decode(String.self, forKey: .term)
        let misspelling = try container.decodeIfPresent(String.self, forKey: .misspelling)
        let learned = try container.decodeIfPresent(String.self, forKey: .learnedFrom)
        starred = try container.decode(Bool.self, forKey: .starred)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        // A missing or non-string source reads as manual; one from a newer
        // build too, keeping its raw value.
        let rawSource = try? container.decode(String.self, forKey: .source)
        source = rawSource.flatMap(DictionarySource.init) ?? .manual
        if let rawSource, DictionarySource(rawValue: rawSource) == nil { unknownSource = rawSource }
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        // Without a list (written before the lists, or saved since by such a
        // build, which drops them): its single string.
        let misspellingList = try container.decodeIfPresent([String].self, forKey: .misspellings)
        let learnedList = try container.decodeIfPresent([String].self, forKey: .learnedFromList)
        misspellings = (misspellingList ?? [misspelling].compactMap { $0 }).filter { !$0.isEmpty }
        learnedFrom = (learnedList ?? [learned].compactMap { $0 }).filter { !$0.isEmpty }
        // Auto-learned entries used to be stored as wrong→right rules. Demote
        // them to plain words so an old edit cannot rewrite unrelated text.
        if misspellingList == nil, source == .auto, !misspellings.isEmpty {
            if learnedFrom.isEmpty { learnedFrom = misspellings }
            misspellings = []
        }
    }

    /// What synthesis would write, except an unknown source is written back
    /// as it was read.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(term, forKey: .term)
        try container.encodeIfPresent(misspellings.first, forKey: .misspelling)
        try container.encode(misspellings, forKey: .misspellings)
        try container.encodeIfPresent(learnedFrom.first, forKey: .learnedFrom)
        try container.encode(learnedFrom, forKey: .learnedFromList)
        try container.encode(starred, forKey: .starred)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(unknownSource ?? source.rawValue, forKey: .source)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    /// Equal apart from `updatedAt`: whether an edit changed anything.
    func sameContent(as other: DictionaryEntry) -> Bool {
        var copy = other
        copy.updatedAt = updatedAt
        return copy == self
    }
}

/// One element of a stored entry list: nil when it doesn't decode, so one
/// bad entry costs only itself.
struct LossyDictionaryEntry: Decodable {
    let entry: DictionaryEntry?

    init(from decoder: Decoder) {
        entry = try? DictionaryEntry(from: decoder)
    }
}

public struct DictionaryStore: Sendable {
    private static let key = "dictionaryEntries"
    private static let tombstonesKey = "dictionaryTombstones"
    static let backupKey = "dictionaryEntries.unreadable"
    private static var defaults: UserDefaults { .standard }

    public init() {}

    /// Entries that don't decode are skipped, not the whole list. When
    /// anything is skipped, or the data isn't a list at all, it is copied to
    /// `backupKey` before the next save replaces it; a backup already there
    /// is never overwritten.
    public func entries() -> [DictionaryEntry] {
        guard let data = Self.defaults.data(forKey: Self.key) else { return [] }
        let decoded = try? JSONDecoder().decode([LossyDictionaryEntry].self, from: data)
        let entries = decoded?.compactMap(\.entry) ?? []
        let skippedAny = decoded.map { entries.count < $0.count } ?? true
        if skippedAny, Self.defaults.data(forKey: Self.backupKey) == nil {
            Self.defaults.set(data, forKey: Self.backupKey)
        }
        return entries
    }

    /// Saves an edit made on this device. Changed entries get a new
    /// `updatedAt` and removed ones a tombstone, so sync can tell the edit
    /// from an older copy on another device.
    public func save(_ entries: [DictionaryEntry]) {
        let now = Date()
        let previous = Dictionary(self.entries().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var stamped = entries
        for index in stamped.indices {
            if let old = previous[stamped[index].id], old.sameContent(as: stamped[index]) { continue }
            stamped[index].updatedAt = now
        }
        var tombstones = self.tombstones()
        let kept = Set(stamped.map(\.id))
        for id in previous.keys where !kept.contains(id) {
            tombstones[id.uuidString] = now
        }
        write(DictionarySnapshot(entries: stamped, tombstones: tombstones), origin: "local")
    }

    // MARK: - Sync

    public func snapshot() -> DictionarySnapshot {
        DictionarySnapshot(entries: entries(), tombstones: tombstones())
    }

    /// Replaces the dictionary with a merged copy from sync, as is.
    public func apply(_ snapshot: DictionarySnapshot) {
        write(snapshot, origin: "sync")
    }

    private func tombstones() -> [String: Date] {
        guard let data = Self.defaults.data(forKey: Self.tombstonesKey),
              let tombstones = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        return tombstones
    }

    private func write(_ snapshot: DictionarySnapshot, origin: String) {
        let encoder = JSONEncoder()
        guard let entries = try? encoder.encode(snapshot.entries),
              let tombstones = try? encoder.encode(snapshot.tombstones) else { return }
        Self.defaults.set(entries, forKey: Self.key)
        Self.defaults.set(tombstones, forKey: Self.tombstonesKey)
        NotificationCenter.default.post(name: .gtDictionaryDidChange, object: origin)
    }

    /// Adds `term`, or new heard forms to the entry already spelled `term`.
    /// Refused only when nothing is new: every given pair is there already,
    /// or no heard form is given and the word is. A typed form the word had
    /// only learned becomes typed. Also refused for a term outside 1–60 chars.
    @discardableResult
    public func add(
        term: String,
        misspelling: String? = nil,
        learnedFrom: String? = nil,
        source: DictionarySource = .manual
    ) -> Bool {
        var current = entries()
        guard Self.add(term: term, misspelling: misspelling, learnedFrom: learnedFrom, source: source, to: &current) else {
            return false
        }
        save(current)
        return true
    }

    private static func add(
        term: String,
        misspelling: String?,
        learnedFrom: String?,
        source: DictionarySource,
        to entries: inout [DictionaryEntry]
    ) -> Bool {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(trimmed.count) else { return false }
        let typed = misspelling.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        let learned = learnedFrom.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        let index = entries.firstIndex { $0.term.lowercased() == trimmed.lowercased() }
        var entry = index.map { entries[$0] } ?? DictionaryEntry(term: trimmed, source: source)
        entry.take(typed: typed.map { [$0] } ?? [], learned: learned.map { [$0] } ?? [])
        guard let index else {
            entries.append(entry)
            return true
        }
        guard entry != entries[index] else { return false }
        entries[index] = entry
        return true
    }

    private static func clean(_ form: String) -> String {
        form.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func autoLearned() -> [DictionaryEntry] {
        entries().filter { $0.source == .auto }
    }

    public func remove(id: UUID) {
        save(entries().filter { $0.id != id })
    }

    /// Renames an entry in place. The id and origin survive so sync treats it
    /// as an edit, not a removal plus an addition. A given `learnedFrom`
    /// replaces the wordings it was learned from.
    public func update(id: UUID, term: String, learnedFrom: String? = nil) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(trimmed.count) else { return }
        var current = entries()
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        current[index].term = trimmed
        if let learnedFrom {
            current[index].learnedFrom = []
            current[index].take(typed: [], learned: [Self.clean(learnedFrom)])
        } else {
            current[index].learnedFrom.removeAll { $0.lowercased() == trimmed.lowercased() }
        }
        save(current)
    }

    /// The user's edit of an entry: its word, every way it is heard, and its
    /// star. The id and source survive; heard forms it learned and still has
    /// stay learned, and the rest are typed. Refused (false) for a term
    /// outside 1–60 chars, or when another entry for the same word already
    /// has one of these pairs (with no heard forms: when it exists at all).
    /// Otherwise an edit onto another entry's word joins that entry, as
    /// adding the same pairs would.
    @discardableResult
    public func edit(id: UUID, term: String, heardAs: [String], starred: Bool) -> Bool {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(trimmed.count) else { return false }
        var current = entries()
        guard let index = current.firstIndex(where: { $0.id == id }) else { return false }
        var forms: [String] = []
        for form in heardAs.map(Self.clean) where !form.isEmpty
            && !forms.contains(where: { $0.lowercased() == form.lowercased() }) {
            forms.append(form)
        }
        var entry = current[index]
        let learned = Set(entry.learnedFrom.map { $0.lowercased() })
        entry.term = trimmed
        entry.misspellings = forms.filter { !learned.contains($0.lowercased()) }
        // A learned form spelled as the word itself teaches nothing, as in
        // `take`. A typed one stays: it is a casing rule.
        entry.learnedFrom = forms.filter { learned.contains($0.lowercased()) && $0.lowercased() != trimmed.lowercased() }
        entry.starred = starred
        guard let other = current.firstIndex(where: { $0.id != id && $0.term.lowercased() == trimmed.lowercased() }) else {
            current[index] = entry
            save(current)
            return true
        }
        // A pair repeated as it is (typed as typed, or learned at all) is
        // refused; a typed form the word had only learned becomes typed.
        let target = current[other]
        guard !entry.heardAs.isEmpty,
              !entry.misspellings.contains(where: { form in target.misspellings.contains { $0.lowercased() == form.lowercased() } }),
              !entry.learnedFrom.contains(where: target.hears) else { return false }
        current[other].take(typed: entry.misspellings, learned: entry.learnedFrom)
        current[other].starred = target.starred || starred
        current.remove(at: index)
        save(current)
        return true
    }

    public func toggleStar(id: UUID) {
        var current = entries()
        if let index = current.firstIndex(where: { $0.id == id }) {
            current[index].starred.toggle()
            save(current)
        }
    }

    // MARK: - Pipeline inputs

    /// Entries in the order a capped list keeps them: starred first, then words
    /// the user added over auto-learned ones (the keyboard can learn hundreds),
    /// then newest.
    public func ranked() -> [DictionaryEntry] {
        entries().sorted {
            if $0.starred != $1.starred { return $0.starred }
            if $0.source != $1.source { return $0.source == .manual }
            return $0.createdAt > $1.createdAt
        }
    }

    /// Vocabulary for the cleanup prompt, cap `vocabularyCap`.
    public func vocabulary() -> [String] {
        ranked().prefix(Self.vocabularyCap).map(\.term)
    }

    public static let vocabularyCap = PromptV1.dictionaryLimit

    /// Whether prioritizing a word can change what is sent: only once the
    /// list outgrows the cap (user-added words already rank above learned
    /// ones), or when some word is prioritized already, to explain its label.
    public static func prioritizingMatters(_ entries: [DictionaryEntry]) -> Bool {
        entries.count > vocabularyCap || entries.contains(where: \.starred)
    }

    /// Vocabulary as it goes over the wire — the SHARED sanitizer for the
    /// writer prompts: dictation cleanup and meeting notes. No speech
    /// recognition request carries the Dictionary: AssemblyAI gets no keyterms
    /// (`RealtimeTranscription`, `MeetingEngine.corrected`).
    ///
    /// Dictionary entries are user/CSV data, so newlines are stripped and each
    /// term capped (audit L31: a crafted entry must not be able to smuggle its
    /// own instruction line into the prompt). Both consumers call this so they
    /// cannot drift apart, and a total-byte ceiling bounds the request whatever
    /// the per-term caps allow. Only CORRECT terms — never misspellings; biasing
    /// a recogniser toward "cooper netties" is actively harmful, and spellings()
    /// sits close enough to be wired up by accident.
    public func sanitizedVocabulary(maxBytes: Int = 8_192) -> [String] {
        var used = 0
        var out: [String] = []
        for term in vocabulary() {
            let clean = String(
                term.replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                    .prefix(60)
            ).trimmingCharacters(in: .whitespaces)
            guard !clean.isEmpty else { continue }
            let cost = clean.utf8.count + 1
            guard used + cost <= maxBytes else { break } // truncate from the END: starred survive
            used += cost
            out.append(clean)
        }
        return out
    }

    /// Spelling hints for the prompt (the first 10 typed heard-as pairs) — starred first,
    /// matching vocabulary(): "Prioritize" in the Dictionary must be true for
    /// both prompt inputs, not just one.
    public func spellings() -> [(wrong: String, right: String)] {
        entries()
            .sorted {
                if $0.starred != $1.starred { return $0.starred }
                return $0.createdAt > $1.createdAt
            }
            .flatMap { entry in entry.misspellings.map { (wrong: $0, right: entry.term) } }
            .prefix(10)
            .map { $0 }
    }

    /// Deterministic rules for the ReplacementEngine: every typed heard-as pair.
    public func replacementRules() -> [ReplacementEngine.Rule] {
        entries().flatMap { entry in entry.misspellings.map { ReplacementEngine.Rule(wrong: $0, right: entry.term) } }
    }

    // MARK: - CSV (data portability)

    public func exportCSV() -> String {
        var lines = ["term,misspelling"]
        // One row per typed heard-as pair, as `importCSV` reads them back.
        for entry in entries() {
            let term = entry.term.replacingOccurrences(of: "\"", with: "\"\"")
            for misspelling in entry.misspellings.isEmpty ? [""] : entry.misspellings {
                let misspelling = misspelling.replacingOccurrences(of: "\"", with: "\"\"")
                lines.append("\"\(term)\",\"\(misspelling)\"")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Quote-aware record splitter: CRLF endings and RFC-4180 quoted newlines
    /// both broke the naive \n split (dropped/mangled rows while reporting
    /// success — production pass 2).
    private func splitRecords(_ csv: String) -> [String] {
        var records: [String] = []
        var current = ""
        var inQuotes = false
        for char in csv {
            if char == "\"" {
                inQuotes.toggle()
                current.append(char)
            } else if !inQuotes, char == "\n" || char == "\r" || char == "\r\n" {
                if !current.isEmpty { records.append(current) }
                current = ""
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { records.append(current) }
        return records
    }

    @discardableResult
    public func importCSV(_ csv: String) -> Int {
        var lines = splitRecords(csv)
        // Only drop the first line when its first CELL is exactly a header word —
        // hasPrefix("term") would eat a real first entry like "terminal" from a
        // headerless file (audit L30 + settings live-audit).
        if let first = lines.first {
            let firstCell = parseCSVLine(first).first?.lowercased() ?? ""
            if ["term", "word", "phrase"].contains(firstCell) {
                lines.removeFirst()
            }
        }
        // Batch: one load + one save. Per-row add() re-decodes the whole store
        // from UserDefaults every time — O(n²) and a visible hitch at the cap.
        // Each row adds what `add` would: a word, or a heard-as pair to it.
        var current = entries()
        var imported = 0
        for line in lines where imported < 1000 {
            let columns = parseCSVLine(line)
            guard let term = columns.first else { continue }
            let misspelling = columns.count > 1 ? columns[1] : nil
            if Self.add(term: term, misspelling: misspelling, learnedFrom: nil, source: .manual, to: &current) {
                imported += 1
            }
        }
        if imported > 0 {
            save(current)
        }
        return imported
    }

    private func parseCSVLine(_ line: String) -> [String] {
        var columns: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var index = 0
        while index < chars.count {
            let char = chars[index]
            switch (char, inQuotes) {
            case ("\"", true) where index + 1 < chars.count && chars[index + 1] == "\"":
                current.append("\"") // RFC 4180 escaped quote (audit L30)
                index += 1
            case ("\"", _):
                inQuotes.toggle()
            case (",", false):
                columns.append(current)
                current = ""
            default:
                current.append(char)
            }
            index += 1
        }
        columns.append(current)
        return columns.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
