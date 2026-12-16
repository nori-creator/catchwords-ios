import Foundation

/// Each character's writing level for this account (④, owner 2026-11-29: 覚え具合は字ごと): a character written well
/// moves from なぞる to 始点だけ to 何も無し to 聽寫, one written badly moves back. Kept on this phone for answering at once,
/// and in the account's `writing_levels` rows so another phone goes on from the same place.
enum WritingLevels {
    private static func key() -> String { "writing.levels.\(SupabaseClient.shared.userId ?? "-")" }

    /// The account whose rows were read in this run.
    private static var syncedFor: String?

    private static var all: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: key()) as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key()) }
    }

    /// Characters written on this phone whose level has not reached the server yet (offline, the app suspended): they
    /// win over the server's row at the next sync and are sent again, so a level never goes back.
    private static var unsent: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "\(key()).unsent") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "\(key()).unsent") }
    }

    static func level(_ ch: Character) -> WritingLevel {
        all[String(ch)].flatMap(WritingLevel.init(rawValue:)) ?? .trace
    }

    /// The word's level: its least practised character (the word is written in dictation only when every character is).
    static func level(word: String) -> WritingLevel {
        word.map(level).min { $0.rawValue < $1.rawValue } ?? .trace
    }

    @discardableResult
    static func record(_ ch: Character, stars: Int) -> WritingLevel {
        let next = level(ch).after(stars: stars)
        all[String(ch)] = next.rawValue
        unsent.insert(String(ch))
        Task { await upload([String(ch): next.rawValue]) }
        return next
    }

    /// Reads the account's levels once a run: the server's rows win, except characters written here that have not been
    /// sent yet; those and the characters the server has not seen are sent up.
    static func sync() async {
        let client = SupabaseClient.shared
        guard let uid = client.userId else { return }
        if syncedFor == uid {
            // Read already this run: only send again what has not reached the server.
            let current = all
            let pending = current.filter { unsent.contains($0.key) }
            if !pending.isEmpty { await upload(pending) }
            return
        }
        struct Row: Decodable { let ch: String; let level: Int }
        guard let rows = try? await client.restAll("writing_levels?select=ch,level&order=ch", as: Row.self, decoder: JSONDecoder()),
              client.userId == uid else { return }
        syncedFor = uid
        var merged = all
        let pending = unsent
        let server = Dictionary(rows.map { ($0.ch, $0.level) }, uniquingKeysWith: { a, _ in a })
        for (ch, lv) in server where !pending.contains(ch) { merged[ch] = lv }
        all = merged
        let toSend = merged.filter { server[$0.key] == nil || pending.contains($0.key) }
        if !toSend.isEmpty { await upload(toSend) }
    }

    private static func upload(_ levels: [String: Int]) async {
        let client = SupabaseClient.shared
        guard let uid = client.userId, !levels.isEmpty else { return }
        let now = SupabaseDate.string(Date())
        let body: [[String: Any]] = levels.map { ["user_id": uid, "ch": $0.key, "level": $0.value, "updated_at": now] }
        do {
            _ = try await client.rest("POST", "writing_levels?on_conflict=user_id,ch", body: body,
                                      prefer: "resolution=merge-duplicates,return=minimal")
            // Sent: those characters follow the server again (unless written again meanwhile at another level).
            guard client.userId == uid else { return }
            let now = all
            unsent = unsent.filter { ch in levels[ch].map { $0 != now[ch] } ?? true }
        } catch {
            // Kept in `unsent`: the next sync sends them.
        }
    }

    /// The deleted account's copy on this phone (its rows went with the account).
    static func removeRecord(userId: String?) {
        guard let userId else { return }
        UserDefaults.standard.removeObject(forKey: "writing.levels.\(userId)")
        UserDefaults.standard.removeObject(forKey: "writing.levels.\(userId).unsent")
        if syncedFor == userId { syncedFor = nil }
    }

    #if DEBUG
    static func set(_ ch: Character, _ level: WritingLevel) {
        all[String(ch)] = level.rawValue
    }
    #endif
}
