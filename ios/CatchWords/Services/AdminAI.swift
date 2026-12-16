import Foundation
import Observation

/// Whether the signed-in account is an admin (web `has_role(admin)`), for the developer section of 設定.
///
/// Asked once per account with `adminGetAiSettings` (web docs/admin-ai-api.md): an admin gets the whole
/// settings, anyone else `{ "isAdmin": false }`. Any failure — a server without the function yet, offline,
/// the demo backend's empty answer — counts as "not an admin", so for everyone else (and the App Review
/// demo account) the app is exactly what it was. Forgotten on sign-out (`AccountCleanup.signedOut`) and
/// whenever another account is signed in.
@Observable
final class AdminAccess {
    static let shared = AdminAccess()

    /// True once the server said so for the account signed in now (until its answer comes on a new launch, the answer
    /// it gave last time on this phone).
    private(set) var isAdmin: Bool = false
    /// The account the answer above belongs to (nil: not asked yet).
    private var checkedUser: String?
    /// The account being asked right now (one request at a time).
    private var checkingUser: String?

    #if DEBUG
    /// CI's pictures of the developer's screens (`-uiPreview study…`): the developer, without a sign-in or the server.
    @ObservationIgnored private var isPreview = false

    func preview() {
        isPreview = true
        isAdmin = true
    }
    #endif

    /// Asks the server unless this account already has an answer. Never throws, never waits in front of a screen.
    func refresh() async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard let uid = SupabaseClient.shared.userId else {
            // Not signed in (yet): no role now, but the kept answer stays for when the account is back.
            isAdmin = false
            checkedUser = nil
            return
        }
        if checkedUser != uid {
            // Another account: the previous answer is not this one's — but this account's own last answer, kept on the
            // phone, holds until the server's comes (the developer's word pictures show the moment the app opens).
            isAdmin = Self.remembered == uid
        }
        guard checkedUser != uid, checkingUser != uid else { return }
        checkingUser = uid
        defer { if checkingUser == uid { checkingUser = nil } }
        do {
            let answer = try await NativeAPI.call("adminGetAiSettings", [:], as: AdminAiSettings.self,
                                                  timeout: 30, asUser: uid)
            guard SupabaseClient.shared.userId == uid else { return }
            isAdmin = answer.isAdmin
            checkedUser = uid
            Self.remembered = answer.isAdmin ? uid : nil
        } catch {
            guard SupabaseClient.shared.userId == uid else { return }
            // Only the server's clear refusal (403: not the developer) is "no" for this account. Anything else — a
            // dropped connection, a time-out, a session not refreshed yet, the server's own failure — may succeed next
            // time (the app's next opening, a visit to 設定): meanwhile the last answer kept on the phone stands (owner
            // 2026-12-06, 1.0.8 (1131): 「過去に取ったはずの単語帳の画像が全部消えて」 — a failed check at launch had
            // taken the developer's pictures away).
            switch error as? APIError {
            case .server(403, _)?:
                isAdmin = false
                checkedUser = uid
                Self.remembered = nil
            default:
                isAdmin = Self.remembered == uid
            }
        }
    }

    /// The developer screen read the settings itself: keep the answer for this account.
    func update(isAdmin: Bool) {
        guard let uid = SupabaseClient.shared.userId else { return }
        self.isAdmin = isAdmin
        checkedUser = uid
        Self.remembered = isAdmin ? uid : nil
    }

    /// Sign-out or account switch: nothing of the previous account's role stays (on the phone neither).
    func clear() {
        isAdmin = false
        checkedUser = nil
        checkingUser = nil
        Self.remembered = nil
    }

    /// The account the server last said is the developer's (only that: a "no" keeps nothing).
    private static var remembered: String? {
        get { UserDefaults.standard.string(forKey: "admin.rememberedUser") }
        set { UserDefaults.standard.set(newValue, forKey: "admin.rememberedUser") }
    }
}

// MARK: - The answers (web src/lib/admin-ai.server.ts). Every field is optional on the wire.

/// `adminGetAiSettings` → `result`.
nonisolated struct AdminAiSettings: Decodable, Sendable {
    var isAdmin: Bool
    var status: AdminAiStatus
    var features: [AdminAiFeature]
    /// Each use of the AI with its own model and backup (server 2026-10-14; empty on an older server).
    var tasks: [AdminAiTaskSetting]
    var providers: [AdminAiProvider]
    var image: AdminAiImage?
    var tts: AdminAiTts?
    /// 「AI を選ぶ」: every provider's models, newest first, with New / in use / folded (server 2026-11-13).
    var catalog: [AdminAiCatalogProvider]
    /// 「使う AI」: what 「全部の用途をこの AI にする」 chose (else the model most uses run on). nil: all on the default.
    var main: AdminAiMain?
    /// The one backup of every use: `"auto"` (the default backup), `"off"` or `"provider:model"`.
    var backup: String
    /// What the default backup is when `backup` is `"auto"` (the word card's).
    var backupAuto: AdminAiBackupAuto?
    /// The AI calls of the last hour.
    var recent: AdminAiRecent
    /// What the last 30 days cost (calls with a known price only).
    var cost30: AdminAiCost30
    /// 「全部の用途をこの AI にする」 can be undone once.
    var undoAvailable: Bool
    /// Each model's 「考える深さ」 (`"provider:model"` → `low` / `medium` / `high` / `xhigh`; Google's Gemini only, owner
    /// 2026-11-27). A model not in it runs at its own default.
    var thinking: [String: String]
    /// The levels to choose from (`auto` = not set, then low → xhigh). Empty on an older server.
    var thinkingLevels: [String]

    enum CodingKeys: String, CodingKey {
        case isAdmin, status, features, tasks, providers, image, tts
        case catalog, main, backup, backupAuto, recent, cost30, undoAvailable, thinking, thinkingLevels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isAdmin = c.adminBool(.isAdmin)
        status = ((try? c.decodeIfPresent(AdminAiStatus.self, forKey: .status)) ?? nil) ?? AdminAiStatus()
        features = c.adminList(AdminAiFeature.self, .features)
        tasks = c.adminList(AdminAiTaskSetting.self, .tasks)
        providers = c.adminList(AdminAiProvider.self, .providers)
        image = (try? c.decodeIfPresent(AdminAiImage.self, forKey: .image)) ?? nil
        tts = (try? c.decodeIfPresent(AdminAiTts.self, forKey: .tts)) ?? nil
        catalog = c.adminList(AdminAiCatalogProvider.self, .catalog)
        main = (try? c.decodeIfPresent(AdminAiMain.self, forKey: .main)) ?? nil
        let b = c.adminStr(.backup)
        backup = b.isEmpty ? "auto" : b
        backupAuto = (try? c.decodeIfPresent(AdminAiBackupAuto.self, forKey: .backupAuto)) ?? nil
        recent = ((try? c.decodeIfPresent(AdminAiRecent.self, forKey: .recent)) ?? nil) ?? AdminAiRecent()
        cost30 = ((try? c.decodeIfPresent(AdminAiCost30.self, forKey: .cost30)) ?? nil) ?? AdminAiCost30()
        undoAvailable = c.adminBool(.undoAvailable)
        thinking = c.adminDict(.thinking)
        thinkingLevels = c.adminStrings(.thinkingLevels)
    }
}

/// `adminSetAiThinking` → `result`: the level saved after one test call at it (`ms`: that call's time; nil for `auto`).
nonisolated struct AdminAiThinkingResult: Decodable, Sendable {
    var level: String
    var ms: Double?

    enum CodingKeys: String, CodingKey { case level, ms }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = c.adminStr(.level)
        ms = c.adminNum(.ms)
    }
}

/// 「考える深さ」: the names of the levels the server takes (Google's `reasoning_effort`).
nonisolated enum AdminAiThinking {
    static let levels = ["auto", "low", "medium", "high", "xhigh"]

    /// Only Google's Gemini takes a level.
    static func applies(to provider: String) -> Bool { provider == "google" }

    static func name(_ level: String) -> String {
        switch level {
        case "low": return L("浅い")
        case "medium": return L("中くらい")
        case "high": return L("深い")
        case "xhigh": return L("いちばん深い")
        default: return L("指定しない（モデルの既定）")
        }
    }
}

/// One provider in 「AI を選ぶ」.
nonisolated struct AdminAiCatalogProvider: Decodable, Sendable, Identifiable {
    var id: String
    var name: String
    var hasKey: Bool
    var error: String?
    var models: [AdminAiCatalogModel]

    enum CodingKeys: String, CodingKey { case id, name, hasKey, error, models }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        let n = c.adminStr(.name)
        name = n.isEmpty ? id : n
        hasKey = c.adminBool(.hasKey)
        error = c.adminOptStr(.error)
        models = c.adminList(AdminAiCatalogModel.self, .models)
    }
}

/// One model in 「AI を選ぶ」 (saved as `provider:id`).
nonisolated struct AdminAiCatalogModel: Decodable, Sendable, Identifiable {
    var id: String
    /// The provider's own name for it (`Gemini 4 Hydrogen`), else the id.
    var name: String
    /// Reads photos (may be chosen for the photo uses).
    var vision: Bool
    /// US dollars per million tokens; nil: no price entered yet.
    var price: AdminAiModelPrice?
    var inUse: Bool
    /// First seen by the server in the last 14 days.
    var isNew: Bool
    /// Under 「古い版・試験版」.
    var folded: Bool

    enum CodingKeys: String, CodingKey { case id, name, vision, price, inUse, isNew, folded }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        let n = c.adminStr(.name)
        name = n.isEmpty ? id : n
        vision = c.adminBool(.vision)
        price = (try? c.decodeIfPresent(AdminAiModelPrice.self, forKey: .price)) ?? nil
        inUse = c.adminBool(.inUse)
        isNew = c.adminBool(.isNew)
        folded = c.adminBool(.folded)
    }
}

nonisolated struct AdminAiModelPrice: Decodable, Sendable {
    var inUsd: Double
    var outUsd: Double
    var custom: Bool

    enum CodingKeys: String, CodingKey { case inUsd, outUsd, custom }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inUsd = c.adminNum(.inUsd) ?? 0
        outUsd = c.adminNum(.outUsd) ?? 0
        custom = c.adminBool(.custom)
    }
}

/// 「使う AI」.
nonisolated struct AdminAiMain: Decodable, Sendable {
    /// `provider:model`.
    var value: String
    var provider: String
    var model: String
    var name: String
    var price: AdminAiModelPrice?
    /// Counted from the uses' settings, not saved with 「全部の用途をこの AI にする」.
    var derived: Bool

    enum CodingKeys: String, CodingKey { case value, provider, model, name, price, derived }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = c.adminStr(.value)
        provider = c.adminStr(.provider)
        model = c.adminStr(.model)
        let n = c.adminStr(.name)
        name = n.isEmpty ? model : n
        price = (try? c.decodeIfPresent(AdminAiModelPrice.self, forKey: .price)) ?? nil
        derived = c.adminBool(.derived)
    }
}

nonisolated struct AdminAiBackupAuto: Decodable, Sendable {
    var provider: String
    var model: String
    var resolved: String

    enum CodingKeys: String, CodingKey { case provider, model, resolved }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.adminStr(.provider)
        model = c.adminStr(.model)
        let r = c.adminStr(.resolved)
        resolved = r.isEmpty ? model : r
    }
}

nonisolated struct AdminAiRecent: Decodable, Sendable {
    var ok: Int = 0
    var failed: Int = 0
    /// nil: no successful call in the hour.
    var avgMs: Double?

    enum CodingKeys: String, CodingKey { case ok, failed, avgMs }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = Int(c.adminNum(.ok) ?? 0)
        failed = Int(c.adminNum(.failed) ?? 0)
        avgMs = c.adminNum(.avgMs)
    }
}

nonisolated struct AdminAiCost30: Decodable, Sendable {
    var usd: Double = 0
    var jpy: Double = 0
    var unpricedCalls: Int = 0
    var usdJpy: Double = 156

    enum CodingKeys: String, CodingKey { case usd, jpy, unpricedCalls, usdJpy }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usd = c.adminNum(.usd) ?? 0
        jpy = c.adminNum(.jpy) ?? 0
        unpricedCalls = Int(c.adminNum(.unpricedCalls) ?? 0)
        usdJpy = c.adminNum(.usdJpy) ?? 156
    }
}

/// `adminTestAiModel` → `result`: one call to the model, not counted in the production log.
nonisolated struct AdminAiModelTest: Decodable, Sendable {
    var ok: Bool
    var ms: Double
    var error: String?

    enum CodingKeys: String, CodingKey { case ok, ms, error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.adminBool(.ok)
        ms = c.adminNum(.ms) ?? 0
        error = c.adminOptStr(.error)
    }
}

/// `adminEstimateAiCost` → `result`: the last 30 days' tokens priced now and with the chosen model.
nonisolated struct AdminAiCostEstimate: Decodable, Sendable {
    var isAdmin: Bool
    var calls: Int
    var nowJpy: Double
    /// nil: the chosen model has no price yet.
    var afterJpy: Double?
    var unpricedNow: Int

    enum CodingKeys: String, CodingKey { case isAdmin, calls, nowJpy, afterJpy, unpricedNow }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isAdmin = c.adminBool(.isAdmin)
        calls = Int(c.adminNum(.calls) ?? 0)
        nowJpy = c.adminNum(.nowJpy) ?? 0
        afterJpy = c.adminNum(.afterJpy)
        unpricedNow = Int(c.adminNum(.unpricedNow) ?? 0)
    }
}

nonisolated struct AdminAiStatus: Decodable, Sendable {
    var ok: Bool = false
    var provider: String?
    var error: String?

    enum CodingKeys: String, CodingKey { case ok, provider, error }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.adminBool(.ok)
        provider = c.adminOptStr(.provider)
        error = c.adminOptStr(.error)
    }
}

/// One AI feature (`scan`, `card`, `review`, …).
nonisolated struct AdminAiFeature: Decodable, Sendable {
    var id: String
    /// `flash-lite` | `flash` | `pro`.
    var tier: String
    var needsVision: Bool
    /// The name and description in each display language (`ja` / `en` / `zh-TW`).
    var label: [String: String]
    var description: [String: String]
    /// The saved value: `"auto"` or `"provider:model"`.
    var value: String
    var provider: String?
    var model: String?
    var resolved: String?
    var error: String?

    enum CodingKeys: String, CodingKey {
        case id, tier, needsVision, label, description, value, provider, model, resolved, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        tier = c.adminStr(.tier)
        needsVision = c.adminBool(.needsVision)
        label = c.adminDict(.label)
        description = c.adminDict(.description)
        let v = c.adminStr(.value)
        value = v.isEmpty ? "auto" : v
        provider = c.adminOptStr(.provider)
        model = c.adminOptStr(.model)
        resolved = c.adminOptStr(.resolved)
        error = c.adminOptStr(.error)
    }
}

/// One use of the AI (`photo_candidates`, `section_regen`, …; web src/lib/ai-task-settings.ts) with the model it
/// uses and the backup it falls back to when that model fails. `ios` marks the uses this app has.
nonisolated struct AdminAiTaskSetting: Decodable, Sendable {
    var id: String
    var feature: String
    /// The group on the screen: `photo` / `card` / `review` / `journal` / `report` (server 2026-11-13).
    var group: String
    /// Runs on 「使う AI」.
    var sameAsMain: Bool
    var needsVision: Bool
    var ios: Bool
    var label: [String: String]
    var description: [String: String]
    /// `"auto"` (the feature's setting / the default) or `"provider:model"`.
    var value: String
    /// `"auto"` (the default backup), `"off"` (none) or `"provider:model"`.
    var backup: String
    var provider: String?
    var model: String?
    var resolved: String?
    var backupProvider: String?
    var backupModel: String?
    var backupResolved: String?
    var error: String?

    enum CodingKeys: String, CodingKey {
        case id, feature, group, sameAsMain, needsVision, ios, label, description, value, backup, provider, model, resolved
        case backupProvider, backupModel, backupResolved, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        feature = c.adminStr(.feature)
        let g = c.adminStr(.group)
        group = g.isEmpty ? "report" : g
        sameAsMain = c.adminBool(.sameAsMain)
        needsVision = c.adminBool(.needsVision)
        ios = c.adminBool(.ios)
        label = c.adminDict(.label)
        description = c.adminDict(.description)
        let v = c.adminStr(.value)
        value = v.isEmpty ? "auto" : v
        let b = c.adminStr(.backup)
        backup = b.isEmpty ? "auto" : b
        provider = c.adminOptStr(.provider)
        model = c.adminOptStr(.model)
        resolved = c.adminOptStr(.resolved)
        backupProvider = c.adminOptStr(.backupProvider)
        backupModel = c.adminOptStr(.backupModel)
        backupResolved = c.adminOptStr(.backupResolved)
        error = c.adminOptStr(.error)
    }
}

/// An AI provider (`google`, `openai`, `openrouter`, …). Never the key itself, only whether there is one.
nonisolated struct AdminAiProvider: Decodable, Sendable {
    var id: String
    var name: String
    var hasKey: Bool
    var models: [String]
    var visionModels: [String]
    var error: String?

    enum CodingKeys: String, CodingKey { case id, name, hasKey, models, visionModels, error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        let n = c.adminStr(.name)
        name = n.isEmpty ? id : n
        hasKey = c.adminBool(.hasKey)
        models = c.adminStrings(.models)
        visionModels = c.adminStrings(.visionModels)
        error = c.adminOptStr(.error)
    }
}

/// The AI images of the text search (`image_generation`).
nonisolated struct AdminAiImage: Decodable, Sendable {
    var provider: String
    var model: String
    /// What a developer saved (nil: the server's environment defaults are in use).
    var saved: AdminAiImageChoice?
    var providers: [AdminAiImageProvider]

    enum CodingKeys: String, CodingKey { case provider, model, saved, providers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.adminStr(.provider)
        model = c.adminStr(.model)
        saved = (try? c.decodeIfPresent(AdminAiImageChoice.self, forKey: .saved)) ?? nil
        providers = c.adminList(AdminAiImageProvider.self, .providers)
    }
}

/// `image.saved`, and the answer of `adminSetImageConfig` (`{ ok, provider, model }`).
nonisolated struct AdminAiImageChoice: Decodable, Sendable {
    var provider: String
    var model: String

    enum CodingKeys: String, CodingKey { case provider, model }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.adminStr(.provider)
        model = c.adminStr(.model)
    }
}

nonisolated struct AdminAiImageProvider: Decodable, Sendable {
    var id: String
    var name: String
    var hasKey: Bool
    var defaultModel: String

    enum CodingKeys: String, CodingKey { case id, name, hasKey, defaultModel }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        let n = c.adminStr(.name)
        name = n.isEmpty ? id : n
        hasKey = c.adminBool(.hasKey)
        defaultModel = c.adminStr(.defaultModel)
    }
}

/// `adminTestImage` → `result`. `image` is a `data:image/…;base64,…` URI or an https URL.
nonisolated struct AdminAiImageTest: Decodable, Sendable {
    var provider: String
    var model: String
    var credentialName: String?
    var ok: Bool
    var image: String?
    var error: String?
    var ms: Double

    enum CodingKeys: String, CodingKey { case provider, model, credentialName, ok, image, error, ms }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.adminStr(.provider)
        model = c.adminStr(.model)
        credentialName = c.adminOptStr(.credentialName)
        ok = c.adminBool(.ok)
        image = c.adminOptStr(.image)
        error = c.adminOptStr(.error)
        ms = ((try? c.decodeIfPresent(Double.self, forKey: .ms)) ?? nil) ?? 0
    }
}

/// The pronunciation voices (`tts_voice`).
nonisolated struct AdminAiTts: Decodable, Sendable {
    var defaultEngine: String
    /// `zh-TW` / `en` / `ja` → the voice in use.
    var languages: [String: AdminAiTtsRow]
    var providers: [AdminAiTtsProvider]

    enum CodingKeys: String, CodingKey { case defaultEngine, languages, providers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultEngine = c.adminStr(.defaultEngine)
        languages = ((try? c.decodeIfPresent([String: AdminAiTtsRow].self, forKey: .languages)) ?? nil) ?? [:]
        providers = c.adminList(AdminAiTtsProvider.self, .providers)
    }
}

nonisolated struct AdminAiTtsRow: Decodable, Sendable {
    /// `default` | `azure` | `gemini` | `elevenlabs`.
    var provider: String
    var voice: String
    var model: String?
    /// `female` | `male` (台湾華語 with Azure / Gemini only).
    var gender: String?
    var incomplete: Bool

    enum CodingKeys: String, CodingKey { case provider, voice, model, gender, incomplete }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let p = c.adminStr(.provider)
        provider = p.isEmpty ? "default" : p
        voice = c.adminStr(.voice)
        model = c.adminOptStr(.model)
        gender = c.adminOptStr(.gender)
        incomplete = c.adminBool(.incomplete)
    }
}

nonisolated struct AdminAiTtsProvider: Decodable, Sendable {
    var id: String
    var name: String
    var hasKey: Bool
    var models: [String]
    /// Language → voice ids (may be empty: the voice id is typed in then).
    var voices: [String: [String]]

    enum CodingKeys: String, CodingKey { case id, name, hasKey, models, voices }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.adminStr(.id)
        let n = c.adminStr(.name)
        name = n.isEmpty ? id : n
        hasKey = c.adminBool(.hasKey)
        models = c.adminStrings(.models)
        voices = ((try? c.decodeIfPresent([String: [String]].self, forKey: .voices)) ?? nil) ?? [:]
    }
}

// MARK: - The cost of the AI (web src/lib/ai-costs.ts, `adminGetAiCosts`)

/// `adminGetAiCosts` → `result`: what each use and each model cost over 1 / 7 / 30 days (Japan time), from the
/// tokens every AI call reported × the price per million tokens. A model without a known price is counted in
/// `unpricedCalls` and costs nothing here until a price is entered.
nonisolated struct AdminAiCosts: Decodable, Sendable {
    var isAdmin: Bool
    var truncated: Bool
    var days: Int
    var usdJpy: Double
    var total: AdminAiCostSum
    var tasks: [AdminAiCostTask]
    var models: [AdminAiCostModel]
    var daily: [AdminAiCostDay]
    var customPrices: [AdminAiCustomPrice]

    enum CodingKeys: String, CodingKey { case isAdmin, truncated, days, usdJpy, total, tasks, models, daily, customPrices }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isAdmin = c.adminBool(.isAdmin)
        truncated = c.adminBool(.truncated)
        days = Int(c.adminNum(.days) ?? 30)
        usdJpy = c.adminNum(.usdJpy) ?? 156
        total = ((try? c.decodeIfPresent(AdminAiCostSum.self, forKey: .total)) ?? nil) ?? AdminAiCostSum()
        tasks = c.adminList(AdminAiCostTask.self, .tasks)
        models = c.adminList(AdminAiCostModel.self, .models)
        daily = c.adminList(AdminAiCostDay.self, .daily)
        customPrices = c.adminList(AdminAiCustomPrice.self, .customPrices)
    }
}

/// The counts and the cost of a group of calls.
nonisolated struct AdminAiCostSum: Decodable, Sendable {
    var calls: Int = 0
    var ok: Int = 0
    var failed: Int = 0
    var tokensIn: Double = 0
    var tokensOut: Double = 0
    var usd: Double = 0
    /// Answered calls whose model has no price (not in `usd`).
    var unpricedCalls: Int = 0

    enum CodingKeys: String, CodingKey { case calls, ok, failed, tokensIn, tokensOut, usd, unpricedCalls }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        calls = Int(c.adminNum(.calls) ?? 0)
        ok = Int(c.adminNum(.ok) ?? 0)
        failed = Int(c.adminNum(.failed) ?? 0)
        tokensIn = c.adminNum(.tokensIn) ?? 0
        tokensOut = c.adminNum(.tokensOut) ?? 0
        usd = c.adminNum(.usd) ?? 0
        unpricedCalls = Int(c.adminNum(.unpricedCalls) ?? 0)
    }
}

nonisolated struct AdminAiCostTask: Decodable, Sendable {
    var task: String
    var ios: Bool
    var label: [String: String]
    var sum: AdminAiCostSum
    var models: [Model]

    nonisolated struct Model: Decodable, Sendable {
        var model: String
        var calls: Int
        /// nil: the model has no price.
        var usd: Double?

        enum CodingKeys: String, CodingKey { case model, calls, usd }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = c.adminStr(.model)
            calls = Int(c.adminNum(.calls) ?? 0)
            usd = c.adminNum(.usd)
        }
    }

    enum CodingKeys: String, CodingKey { case task, ios, label, models }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        task = c.adminStr(.task)
        ios = c.adminBool(.ios)
        label = c.adminDict(.label)
        sum = (try? AdminAiCostSum(from: decoder)) ?? AdminAiCostSum()
        models = c.adminList(Model.self, .models)
    }
}

nonisolated struct AdminAiCostModel: Decodable, Sendable {
    var model: String
    var sum: AdminAiCostSum
    var price: AdminAiPrice?

    enum CodingKeys: String, CodingKey { case model, price }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = c.adminStr(.model)
        sum = (try? AdminAiCostSum(from: decoder)) ?? AdminAiCostSum()
        price = (try? c.decodeIfPresent(AdminAiPrice.self, forKey: .price)) ?? nil
    }
}

/// US dollars per million tokens, and where the number comes from (`custom` = typed in on this screen).
nonisolated struct AdminAiPrice: Decodable, Sendable {
    var inUsd: Double
    var outUsd: Double
    var source: String
    var custom: Bool

    enum CodingKeys: String, CodingKey { case inUsd, outUsd, source, custom }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inUsd = c.adminNum(.inUsd) ?? 0
        outUsd = c.adminNum(.outUsd) ?? 0
        source = c.adminStr(.source)
        custom = c.adminBool(.custom)
    }
}

nonisolated struct AdminAiCostDay: Decodable, Sendable {
    var day: String
    var calls: Int
    var usd: Double

    enum CodingKeys: String, CodingKey { case day, calls, usd }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = c.adminStr(.day)
        calls = Int(c.adminNum(.calls) ?? 0)
        usd = c.adminNum(.usd) ?? 0
    }
}

nonisolated struct AdminAiCustomPrice: Decodable, Sendable {
    var model: String
    var inUsd: Double
    var outUsd: Double

    enum CodingKeys: String, CodingKey { case model, inUsd, outUsd }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = c.adminStr(.model)
        inUsd = c.adminNum(.inUsd) ?? 0
        outUsd = c.adminNum(.outUsd) ?? 0
    }
}

/// Lenient fields: missing, null or of another type → the empty value, never a failed decode.
private extension KeyedDecodingContainer {
    nonisolated func adminStr(_ k: Key) -> String { ((try? decodeIfPresent(String.self, forKey: k)) ?? nil) ?? "" }
    nonisolated func adminOptStr(_ k: Key) -> String? {
        let s = ((try? decodeIfPresent(String.self, forKey: k)) ?? nil) ?? ""
        return s.isEmpty ? nil : s
    }
    nonisolated func adminBool(_ k: Key) -> Bool { ((try? decodeIfPresent(Bool.self, forKey: k)) ?? nil) ?? false }
    nonisolated func adminStrings(_ k: Key) -> [String] {
        ((try? decodeIfPresent([String].self, forKey: k)) ?? nil) ?? []
    }
    nonisolated func adminDict(_ k: Key) -> [String: String] {
        ((try? decodeIfPresent([String: String].self, forKey: k)) ?? nil) ?? [:]
    }
    nonisolated func adminList<T: Decodable>(_ type: T.Type, _ k: Key) -> [T] {
        ((try? decodeIfPresent([T].self, forKey: k)) ?? nil) ?? []
    }
    /// A number (JSON numbers decode as Double whether written 3 or 3.0); nil when missing or not a number.
    nonisolated func adminNum(_ k: Key) -> Double? {
        let v = (try? decodeIfPresent(Double.self, forKey: k)) ?? nil
        return v.flatMap { $0.isFinite ? $0 : nil }
    }
}
