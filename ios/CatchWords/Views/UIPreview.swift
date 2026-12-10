import SwiftUI
import StoreKit

/// Screens the GitHub "iOS check" opens directly (launch argument `-uiPreview <name>`), so changes to
/// animation and design can be photographed on the simulator without an iPhone, a login, or the network.
/// Development (DEBUG) builds only — App Store builds never read the argument.
enum UIPreview {
    static var requested: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "uiPreview")
        #else
        return nil
        #endif
    }

    /// The requested scene, parsed once (it sets the display language, so never during a redraw).
    static let parsed: (scene: String, dark: Bool, duo: Bool, land: Bool)? = requested.map(parse)

    /// "settings-en-dark" → scene "settings", English, dark; "…-duo" → on iPhone Duo's inner screen held upright, "…-duoland"
    /// → held sideways (`DuoCanvas`). Sets
    /// the display language as a side effect, and puts the per-device choices a scene may set (発音表記, the developer's
    /// trials) back to their defaults first, so one scene's choice never leaks into the next launch on the same simulator.
    static func parse(_ raw: String) -> (scene: String, dark: Bool, duo: Bool, land: Bool) {
        var parts = raw.split(separator: "-").map(String.init)
        var dark = false
        var duo = false
        var land = false
        var lang = "ja"
        // Any display language's code ("ko", "vi" …; "zh" for zh-TW) picks the language.
        let codes = Set(L10n.supported.filter { !$0.contains("-") } + ["zh"])
        while let last = parts.last, parts.count > 1, last == "dark" || last == "duo" || last == "duoland" || codes.contains(last) {
            if last == "dark" { dark = true } else if last == "duo" { duo = true } else if last == "duoland" { duo = true; land = true }
            else { lang = last == "zh" ? "zh-TW" : last }
            parts.removeLast()
        }
        L10n.lang = lang
        for key in ["reading.pref", "chunk.posColors", "detail.review", "detail.reviewHide", "detail.textScale", "detail.speechRate",
                    "coach.chunkSwap", PaperTone.storageKey, PageRule.storageKey, InkTone.storageKey] + DevChoices.retiredKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        return (parts.joined(separator: "-"), dark, duo, land)
    }
}

/// CI photographs screens from outside the app (`xcrun simctl io screenshot`, .github/workflows/ios-check.yml),
/// where XCUITest's `waitForExistence` is not available. Instead the app leaves a file in
/// Caches/ui-ready/<name> once a known element of the screen is on screen, and the workflow waits for that
/// file before the first picture — so a slow launch or an entrance transition is never captured as a blank
/// frame. DEBUG builds launched with `-uiPreview` / `-uiDemo` only; nothing is written otherwise.
enum UIReady {
    static func mark(_ name: String) {
        #if DEBUG
        guard UIPreview.requested != nil || DemoBackend.isOn else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ui-ready", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data().write(to: dir.appendingPathComponent(name))
        #endif
    }
}

extension View {
    /// Marks the screen ready for CI's screenshots once this element has appeared (plus a short settle, so
    /// the first frame has been drawn). No effect in App Store builds.
    func uiReady(_ name: String) -> some View {
        #if DEBUG
        onAppear {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                UIReady.mark(name)
            }
        }
        #else
        self
        #endif
    }
}

#if DEBUG
struct UIPreviewRoot: View {
    let name: String
    /// "-duo": the scene on iPhone Duo's inner screen (the regular width class), scaled to the simulator (`DuoCanvas`);
    /// "-duoland": the inner screen held sideways.
    var duo: Bool = false
    var land: Bool = false
    @State private var router = AppRouter()

    var body: some View {
        Group {
            if duo { DuoCanvas(landscape: land) { scene } } else { scene }
        }
        // Scenes that mark a known element of their own (the quiz card, the analysis view, the web-images
        // section) are ready only when that element is up; every other scene when its root appears.
        .uiReady(Self.marksOwnElement.contains(name) ? "root-\(name)" : "preview")
        .environment(router)
    }

    @ViewBuilder
    private var scene: some View {
        Group {
            switch name {
            case "cutout": CelebrationPreview(withCutout: false)
            case "picker": PickerPreview()
            case "japicker": PickerPreview(learning: "ja")
            case "enpicker": PickerPreview(learning: "en")
            // The owner's desk (2026-10-15): tablet, cup, stylus, tissue — each tag on its own thing; and the same
            // answer without any position, the tags spread instead of piled in the middle.
            case "picker4": PickerPreview(desk: .placed)
            case "picker4-nopos": PickerPreview(desk: .unplaced)
            case "tabbar": TabBarPreview()
            case "readings": ChunkReadingsPreview(pref: "zhuyin")
            case "readings-pinyin": ChunkReadingsPreview(pref: "pinyin")
            // A narrow card: the chunks shrink to stay on one line, down to 80% (owner 2026-10-16), and only then wrap.
            case "chunks-narrow": ChunkReadingsPreview(pref: "zhuyin", width: 290)
            case "reports": AdminReportsPreview()
            // 設定 › 開発者 › 分析 with a made-up 30 days (owner 2026-11-05), one scene per tab.
            case "analytics": AnalyticsPreview(tab: .overview)
            case "analytics-first": AnalyticsPreview(tab: .first)
            case "analytics-keep": AnalyticsPreview(tab: .retention)
            case "analytics-users": AnalyticsPreview(tab: .users)
            case "analytics-quality": AnalyticsPreview(tab: .quality)
            // One person's page (owner 2026-11-13): numbers, areas, hours, the tutorial and features — a made-up person.
            case "analytics-person": AnalyticsPersonPreview()
            case "map": MapPreview()
            case "reward": CelebrationPreview()
            case "variants": PickerPreview(autoOpen: true)
            case "choose": PickerPreview(autoOpen: true, holdOpen: true)
            case "typed": PickerPreview(typed: true)
            // The blue-white light round what the learner waits for (`waitBeam`, owner 2026-11-24).
            case "waitsearch": PickerPreview(lookingUp: true)
            case "waitsearch-choose": PickerPreview(autoOpen: true, holdOpen: true, lookingUp: true)
            case "waitword": WaitWordPreview()
            case "waitsave": UnsavedWordPreview(saving: true)
            case "waithero": HeroPickerPreview(saving: "object")
            case "get": CelebrationPreview(replay: 4.6)
            case "get-again": CelebrationPreview(replay: 4.6, again: true)
            case "landing": LandingPreview()
            case "landing-again": LandingPreview(again: true)
            // The same landing into a dex the size of the owner's (about 230 words, owner 2026-11-27: the add to 図鑑
            // stopped as the sticker hit its square), its cut-out as large as a camera's.
            case "landing-many": LandingPreview(many: true)
            case "analyzing": ScanPreview(namesAfter: 2.4).uiReady("preview")
            case "scanslow": ScanPreview(namesAfter: 6.0).uiReady("preview")
            case "hero": HeroPickerPreview()
            case "memorial": MemorialPreview()
            // The praise after a catch (owner 2026-10-25): a top % among all users, and the first to catch a word.
            case "praise": PraisePreview(kind: .wordsTop)
            case "praise-first": PraisePreview(kind: .firstCatcher)
            case "praise-retention": PraisePreview(kind: .retentionTop)
            // The system's rating sheet asked on the word after a praise (in a debug build iOS always shows it).
            case "review-ask": ReviewAskPreview()
            case "carousel": CarouselPreview()
            case "detail": DetailPreview()
            case "tips": TipsPreview()
            // 「作り直す」: the section breaks into dust and the new text gathers back (owner 2026-10-16), on a loop.
            case "regen": RegenPreview()
            case "examples": ExamplesPreview()
            case "sunscreen": SunscreenExamplesPreview()
            case "unsaved": UnsavedWordPreview()
            case "devlog": DevLogPreview()
            case "selfie": SelfieDetailPreview(original: false)
            case "selfie-original": SelfieDetailPreview(original: true)
            case "slides": SlidesPreview()
            case "chunks": ChunkWheelPreview()
            // 「使い方パターン」 (owner 2026-10-23): 馬桶 with three patterns, zhuyin / pinyin / the parts of speech on.
            case "patterns": PatternsPreview(pref: "zhuyin", pos: false)
            case "patterns-pinyin": PatternsPreview(pref: "pinyin", pos: false)
            case "patterns-pos": PatternsPreview(pref: "zhuyin", pos: true)
            // An older card (no usage_patterns): its examples and formulas paired up and numbered the same way.
            case "patterns-legacy": PatternsPreview(pref: "pinyin", pos: false, legacy: true)
            // 版25 (docs/word-detail-design.md §12): 水晶手鍊 as in the mock — the top, each card, pinyin, the text sizes,
            // the review blur and the settings panel.
            case "word25": Word25Preview(variant: "")
            case "word25-chunks": Word25Preview(variant: "chunks")
            case "word25-pinyin": Word25Preview(variant: "pinyin")
            case "word25-examples": Word25Preview(variant: "examples")
            case "word25-pinyinex": Word25Preview(variant: "pinyinex")
            case "word25-xl": Word25Preview(variant: "xl")
            case "word25-small": Word25Preview(variant: "small")
            case "word25-related": Word25Preview(variant: "related")
            case "word25-memo": Word25Preview(variant: "memo")
            case "word25-links": Word25Preview(variant: "links")
            case "word25-review": Word25Preview(variant: "review")
            case "word25-reviewzh": Word25Preview(variant: "reviewzh")
            case "word25-panel": Word25Preview(variant: "panel")
            // A word whose chunks use its short form (雨傘 → 帶傘・撐傘・收傘, owner 2026-11-21): the note under the chunks.
            case "shortform": ShortFormPreview(focus: .usageChunks)
            case "shortform-examples": ShortFormPreview(focus: .example)
            case "jadetail": LanguageCardPreview(kind: .ja)
            case "quiz": ReviewPreview(learning: "zh-TW", answered: false)
            case "answer": ReviewPreview(learning: "zh-TW", answered: true)
            case "jaquiz": ReviewPreview(learning: "ja", answered: false)
            case "enanswer": ReviewPreview(learning: "en", answered: true)
            case "endetail": LanguageCardPreview(kind: .en)
            case "settings": SettingsView()
            case "aisettings": AdminAiSettingsPreview()
            case "aistats": AdminAiStatsPreview()
            case "speakfeedback": SpeakFeedbackPreview()
            case "speakfeedback-chart": SpeakFeedbackPreview(scrollTo: "speakFeedback.chart")
            case "speakfeedback-good": SpeakFeedbackPreview(good: true)
            case "explain": ExplainPreview(asked: true)
            case "explain-ask": ExplainPreview(asked: false)
            case "speaksummary": SpeakSummaryPreview()
            case "speakgate": SpeakGatePreview()
            case "tonecause": ToneCausePreview()
            case "tonerecall": ToneRecallPreview()
            // 「聞き分けの練習」 (TonePairDrill, 2026-12-07): a fixed word answered wrong; one of the learner's words
            // before the answer; the card on the daily page.
            case "tonepair": TonePairPreview(own: false)
            case "tonepair-own": TonePairPreview(own: true)
            case "tonepair-card": TonePairCardPreview()
            // 「変調の練習」 (ToneRuleDrill, 2026-12-07): 你好 before the answer; 一樣 answered wrong; the end of a
            // session; the card on the daily page.
            case "tonerule": ToneRulePreview(kind: .third)
            case "tonerule-yi": ToneRulePreview(kind: .yi)
            case "tonerule-card": ToneRuleCardPreview()
            case "tonerule-say": ToneRulePreview(kind: .third, chosen: 2, spoken: .notMade)
            // 「声の動かし方の練習」 (ToneSayDrill, 2026-12-07): 中文 (a 2nd tone after a 1st) before a try; the same
            // after a try heard as a 3rd; the card on the daily page.
            case "tonesay": ToneSayPreview()
            case "tonesay-heard": ToneSayPreview(heard: true)
            case "tonesay-card": ToneSayCardPreview()
            // 「つなげても崩れない？」 (ToneCarry, 2026-12-09): 同學 alone before a try; the result after 學 held alone and
            // broke in 同學說 (heard as a 3rd); the summary; the card on the daily page.
            case "tonecarry": ToneCarryPreview()
            case "tonecarry-result": ToneCarryPreview(result: true)
            case "tonecarry-summary": ToneCarryPreview(summary: true)
            case "tonecarry-card": ToneCarryCardPreview()
            // 「発音の健康診断」 (PronunciationCheckup, 2026-12-08): the result as the colour map (a learner whose 3rd tone
            // is neither heard nor said, compared with a month before), a question of each part, the daily page's card.
            case "checkup": CheckupPreview()
            case "checkup-listen": CheckupPreview(part: .listen)
            case "checkup-say": CheckupPreview(part: .say)
            case "checkup-recall": CheckupPreview(part: .recall)
            case "checkup-card": CheckupCardPreview()
            // 「言い分け」 (ToneContrastDrill, 2026-12-08): 買 / 賣 with 賣 asked, before a try; after a try taken for 買;
            // the card on the daily page.
            case "tonecontrast": ToneContrastPreview()
            case "tonecontrast-heard": ToneContrastPreview(share: 0.18)
            case "tonecontrast-card": ToneContrastCardPreview()
            case "tonetrace": ToneTracePreview(stage: .watch)
            case "tonetrace-result": ToneTracePreview(stage: .result)
            case "tonetrace-card": ToneTraceCardPreview()
            case "sentencereading": SentenceReadingPreview(result: false)
            case "sentencereading-result": SentenceReadingPreview(result: true)
            case "sentencereading-card": SentenceReadingCardPreview()
            case "weakness": WeaknessPreview()
            case "aicosts": AdminAiCostsPreview()
            // 「AI を選ぶ」 (2026-11-13): Google's list newest first, New marks, a folded preview.
            case "aipicker": AdminAiPickerPreview()
            case "auth": AuthView()
            // The same page (owner 2026-10-29): the sign-in side, and each side with its mail fields open.
            case "signin": AuthView(startSignIn: true)
            case "signin-mail": AuthView(startSignIn: true, startMail: true)
            case "signup-mail": AuthView(startMail: true)
            case "onboarding": OnboardingView {}
            // The first screens (owner 2026-10-27): the goals, the ready screen; the first guide's card over the tab bar,
            // after the catch, and its end; the welcome screen's opening, frame by frame.
            case "obgoals": OnboardingView(start: .questions, step: 3) {}
            // The TOCFL level now and the goal (owner 2026-10-28).
            case "oblevel": OnboardingView(start: .questions, step: 4) {}
            case "oblevel-wheel": OnboardingView(start: .questions, step: 4, levelWheel: .now) {}
            case "obready": OnboardingView(start: .ready) {}
            // The first guide, step by step over the real screens (owner 2026-10-28's order): the camera, the cut-out
            // on the home, the 図鑑's tab and views, the word page's sections, the memory curve, the end.
            case "tour": TourPreview(step: .tapCamera)
            case "tour-home": HomePreview(metAgain: true)
                .overlayPreferenceValue(TourAnchorKey.self) { anchors in
                    TourLayer(step: .homeAdded, anchors: anchors, onNext: {}, onSkip: {})
                }
            // The choose screen of a thing with several ways to say it (owner 2026-11-23): its rows lit, the card saying that
            // choosing one moves on.
            case "tour-choose", "tour-choose-pill": PickerPreview(autoOpen: true, holdOpen: true)
                .overlayPreferenceValue(TourAnchorKey.self) { anchors in
                    TourLayer(step: .choose, anchors: anchors, onNext: {}, onSkip: {})
                }
                .onAppear { router.tour = .choose }
            case "tour-dextab": TourPreview(step: .dexTab)
            // The 図鑑's views (owner 2026-11-24): the small bar over the tab bar; its 次へ and the next view's lit button
            // from the start (owner 2026-11-25). The "-touched" names are kept for the CI's lists (the same screen now).
            case "tour-dexcover", "tour-dexcover-touched": DexTourPreview(step: .dexCover)
            case "tour-dexmap", "tour-dexmap-touched": DexTourPreview(step: .dexMap)
            case "tour-dexgrid", "tour-dexgrid-touched": DexTourPreview(step: .dexGrid)
            case "tour-shadow": DexTourPreview(step: .dexShadow)
            case "tour-word": DetailPreview()
                .overlayPreferenceValue(TourAnchorKey.self) { anchors in
                    TourLayer(step: .wordSection, anchors: anchors, onNext: {}, onSkip: {}, bottomClearance: 12,
                              section: router.tourSection)
                }
                .onAppear {
                    router.tourSection = .usageChunks
                    router.tour = .wordSection
                }
            case "tour-sections": DetailPreview()
                .overlayPreferenceValue(TourAnchorKey.self) { anchors in
                    TourLayer(step: .wordSettings, anchors: anchors, onNext: {}, onSkip: {}, bottomClearance: 12)
                }
                .onAppear { router.tour = .wordSettings }
            case "tour-curve": CurveTourPreview()
            case "tourdone": TourCompleteView(sticker: SampleSticker.make(reader: L10n.lang, takenAt: Date())) {}
            // The sample 珍珠奶茶 a new account starts with (owner 2026-10-28): alone on the home and in the dex.
            case "home-sample": HomePreview(sampleOnly: true)
            case "dex-sample": SampleDexPreview()
            // Every view of the 図鑑 has it (owner 2026-10-29), the map with its pin in Taipei.
            case "dex-sample-cover": SampleDexPreview(mode: .cover)
            case "dex-sample-map": SampleDexPreview(mode: .map)
            case "dex-sample-list": SampleDexPreview(mode: .list)
            // The app's opening (owner 2026-10-28): the drop, the flood, the mark, C and W, CatchWords, the lift — onto
            // the welcome screen (a new or signed-out user) and onto the home (signed in).
            case "launch": ZStack { AuthView(); LaunchIntro {} }
            case "launch-home": ZStack { HomePreview(); LaunchIntro {} }
            case "authopen": AuthView()
            case "aiconsent": AIConsentView()
            case "paywall": PaywallView()
            case "dex": DexView()
            // しらべる (owner 2026-11-08): the first screen, a search's answer, one entry.
            // 文字で撮る単語帳 (2026-11-29): the words of a page, read and all in; and while they are still coming.
            case "textscan": TextScanPreview(reading: false)
            case "textscan-reading": TextScanPreview(reading: true)
            case "textscan-session": TextScanPreview(session: TextScanPreviewData.session())
            // 「単語帳に追加しました」 (2026-12-06): the words flying into the book, and its last moment.
            case "textscan-added": TextScanAddedPreview(frozen: false)
            case "textscan-added-end": TextScanAddedPreview(frozen: true)
            // 囲んで調べる (2026-12-05): the page full screen, characters drawn round, and the word they were.
            case "textscan-pick": TextPickPreview(found: false)
            case "textscan-pick-found": TextPickPreview(found: true)
            // The wordbooks' shelf (2026-11-29: oak, covers in three columns) with its panel, the other looks, and a book.
            case "shelf": ShelfPreview()
            case "shelf-panel": ShelfPreview(panel: true)
            case "shelf-spines": ShelfPreview(material: .walnut, layout: .spines)
            case "shelf-list": ShelfPreview(material: .concrete, layout: .list)
            case "shelf-plain": ShelfPreview(material: .none, layout: .two)
            case "shelf-empty": ShelfPreview(empty: true)
            case "book": BookPagePreview()
            // ほかの単語帳にまとめる (2026-12-05): the other books to put this one into.
            case "bookmove": BookMovePreview()
            // 表紙を切り抜く (2026-11-30): a cover photographed on a desk, its corners found and drawn.
            case "bookcover-crop": CoverCropPreview()
            // 単語の絵 (Pro, 2026-11-29): on the book's rows, on the review's answer, and at the top of a word's page.
            case "book-pictures": BookPagePicturesPreview()
            case "bookquiz-picture": BookQuizPicturePreview()
            case "wordpicture": WordPicturePagePreview(made: true)
            case "wordpicture-make": WordPicturePagePreview(made: false)
            // 4コマ (2026-12-07): 話で見る one panel at a time, and the word page with the 2×2 and 「話で見る」.
            case "wordstory": WordStoryPreview()
            case "wordstory-pinyin": WordStoryPreview(pinyin: true)
            case "wordpicture-comic": WordPictureComicPagePreview()
            // 単語帳の語の詳しい解説 (2026-11-30): 公式・ニュアンス・似た語との違い・由来.
            case "book-deep": BookDeepPreview()
            case "book-deep-lower": BookDeepPreview(lower: true)
            // The wordbook review (③, owner 2026-11-29: B 撮った頁で): a question on the page, its answer, the tones, the
            // microphone, the round's end, a word without its page, and the review tab's 単語帳 side.
            case "bookquiz": BookQuizPreview(scene: .ask)
            case "bookquiz-answered": BookQuizPreview(scene: .answered)
            case "bookquiz-tone": BookQuizPreview(scene: .tone)
            case "bookquiz-say": BookQuizPreview(scene: .say)
            case "bookquiz-done": BookQuizPreview(scene: .done)
            case "bookquiz-card": BookQuizPreview(scene: .card)
            // ④ the writing question (なぞる on the page) and 聽寫の練習.
            case "bookquiz-write": BookQuizPreview(scene: .write)
            case "bookquiz-dictation": BookQuizPreview(scene: .dictation)
            case "bookreview": BookReviewHomePreview()
            // The developer's 学習 (owner 2026-12-10: 「画面を確認したい…ごちゃごちゃしてないか？分かりにくくないか」): made-up
            // lessons (`CoursePreviewData`), the developer's view without a sign-in.
            case "study": StudyTabPreview()
            case "study-books": StudyTabPreview(startAt: "books")
            case "study-grammar": StudyTabPreview(startAt: "grammar")
            case "study-pron": StudyTabPreview(startAt: "pron")
            case "study-lesson": CourseLessonPreview()
            case "study-grammarstep": CourseGrammarStepPreview()
            case "study-wquiz": CourseWordQuizPreview(kind: .listen)
            case "study-wquiz-meaning": CourseWordQuizPreview(kind: .meaning)
            case "study-wquiz-say": CourseWordQuizPreview(kind: .say)
            case "study-wquiz-done": CourseWordQuizPreview(kind: nil, done: true)
            case "study-gquiz": CourseGrammarQuizPreview(kind: .pick)
            case "study-gquiz-order": CourseGrammarQuizPreview(kind: .order)
            case "study-gquiz-say": CourseGrammarQuizPreview(kind: .say)
            case "study-gquiz-done": CourseGrammarQuizPreview(kind: nil, done: true)
            case "study-dex": StudyDeveloperPreview()
            case "study-settings": StudyDeveloperPreview(settings: true)
            case "lookup": LookupSearchPreview(answered: false)
            case "lookup-results": LookupSearchPreview(answered: true)
            case "lookup-entry": LookupEntryPreview()
            case "done": DonePreview()
            case "home": HomePreview()
            case "home-again": HomePreview(metAgain: true)
            // The diary (2026-10-24): today's page as the iPhone's sheet shows it, and the album as a book on a wide screen.
            case "diary": DiaryPreview()
            // The same page on blush paper, grid rules and plum ink (「紙とインク」).
            case "diary-style": DiaryPreview(paper: .blush, rule: .grid, ink: .plum)
            case "spread": SpreadPreview()
            // Yesterday's right page held mid-turn under a finger (the page curl), and the cover half open.
            case "spread-curl": SpreadPreview(held: (direction: .forward, progress: 0.36, lift: 0.68))
            case "spread-curl-late": SpreadPreview(held: (direction: .forward, progress: 0.72, lift: 0.8))
            case "spread-cover": SpreadCoverPreview()
            // 「振り返る」 (2026-10-25): on the book it takes the left page's place; on the iPhone it is a sheet.
            case "spread-lookback": SpreadPreview(lookBack: true)
            case "diary-lookback": DiaryLookBackPreview()
            // The correction (2026-10-25): the sentence checks under the text, and the finished diary's correction.
            case "diary-notes": DiaryPreview(notes: true)
            case "diary-correction": DiaryCorrectionPreview()
            // CI's video: yesterday's spread turning over to today by itself.
            case "spread-turn": SpreadPreview(held: nil, demoTurn: true)
            case "camblocked": CameraBlockedPreview()
            case "homeload": VStack(spacing: 20) {
                AlbumSkeleton().frame(height: 440)
                AlbumLoadFailed(message: L("通信できませんでした。電波のよい場所でもう一度お試しください。")) {}.frame(height: 300)
            }.padding(16).background(HomeBackground())
            default: Text("unknown preview: \(name)")
            }
        }
    }

    private static let marksOwnElement: Set<String> = ["analyzing", "scanslow", "quiz", "answer", "jaquiz", "enanswer",
                                                       "variants", "choose", "landing", "landing-again", "landing-many", "typed"]
}

/// The catch scan's photo for the simulator (Vision's cut-out does not run there): a mango on a plate and a cup,
/// drawn from the same shapes as its label mask, so the outlines traced from the mask (`CatchOutlineTracer`, the
/// app's own code) sit on the things in the photo.
enum ScanFixtures {
    static let size = CGSize(width: 900, height: 1200)

    private static let mango = CGRect(x: 280, y: 500, width: 340, height: 270)
    private static let plate = CGRect(x: 150, y: 640, width: 600, height: 180)
    private static let cup = CGRect(x: 640, y: 380, width: 160, height: 210)
    private static let handle = CGRect(x: 780, y: 430, width: 70, height: 90)

    static let photo: UIImage = UIGraphicsImageRenderer(size: size).image { ctx in
        let c = ctx.cgContext
        let colors = [UIColor(red: 0.72, green: 0.84, blue: 0.93, alpha: 1).cgColor,
                      UIColor(red: 0.95, green: 0.9, blue: 0.82, alpha: 1).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height * 0.55), options: [])
        }
        UIColor(red: 0.66, green: 0.5, blue: 0.36, alpha: 1).setFill()
        c.fill(CGRect(x: 0, y: size.height * 0.55, width: size.width, height: size.height * 0.45))
        UIColor(white: 0.97, alpha: 1).setFill()
        c.fillEllipse(in: plate)
        UIColor(red: 0.2, green: 0.45, blue: 0.85, alpha: 1).setFill()
        c.fill(cup)
        c.setStrokeColor(UIColor(red: 0.2, green: 0.45, blue: 0.85, alpha: 1).cgColor)
        c.setLineWidth(22)
        c.strokeEllipse(in: handle.insetBy(dx: 11, dy: 11))
        UIColor(red: 1, green: 0.72, blue: 0.16, alpha: 1).setFill()
        c.fillEllipse(in: mango)
        UIColor(red: 0.95, green: 0.45, blue: 0.2, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 470, y: 530, width: 120, height: 100))
    }

    /// The label mask (a quarter of the photo's size): 1 mango, 2 plate, 3 cup — the mango in front of the plate.
    private static let labels: (mask: [UInt8], width: Int, height: Int) = {
        let w = Int(size.width / 4), h = Int(size.height / 4)
        var mask = [UInt8](repeating: 0, count: w * h)
        func inEllipse(_ r: CGRect, _ p: CGPoint) -> Bool {
            let dx = (p.x - r.midX) / (r.width / 2), dy = (p.y - r.midY) / (r.height / 2)
            return dx * dx + dy * dy <= 1
        }
        func inRing(_ r: CGRect, _ p: CGPoint) -> Bool {
            inEllipse(r, p) && !inEllipse(r.insetBy(dx: 22, dy: 22), p)
        }
        for y in 0..<h {
            for x in 0..<w {
                let p = CGPoint(x: CGFloat(x) * 4 + 2, y: CGFloat(y) * 4 + 2)
                var v: UInt8 = 0
                if inEllipse(plate, p) { v = 2 }
                if cup.contains(p) || inRing(handle, p) { v = 3 }
                if inEllipse(mango, p) { v = 1 }
                mask[y * w + x] = v
            }
        }
        return (mask: mask, width: w, height: h)
    }()

    static let outlines: [CatchOutline] = CatchOutlineTracer.outlines(mask: labels.mask, width: labels.width,
                                                                      height: labels.height)

    /// Where each thing's tag sits, by label, as `InstanceMasks.anchors` measures it from Vision's mask on a phone.
    static let anchors: [Int: CGPoint] = CatchAnchor.anchors(mask: labels.mask, width: labels.width, height: labels.height)

    /// What the AI "names": the mango (two names), the plate and the cup, each on its thing (0–1000 of the photo).
    static func candidates() -> [Candidate] {
        let i = L10n.lang == "en" ? 1 : L10n.lang == "zh-TW" ? 2 : 0
        func c(_ head: String, _ zy: String, _ meaning: [String], _ register: String?, _ group: Int, _ x: Double, _ y: Double) -> Candidate {
            Candidate(kind: "object", headword: head, zhuyin: zy, pinyin: "", meaningJa: meaning[i], pos: NativeAPI.defaultPos,
                      point: [x, y], confidence: 0.9, alternatives: [], distinction: "", register: register, group: group)
        }
        return [c("芒果", "ㄇㄤˊ ㄍㄨㄛˇ", ["マンゴー", "mango", "芒果"], "common", 0, 500, 530),
                c("愛文芒果", "ㄞˋ ㄨㄣˊ ㄇㄤˊ ㄍㄨㄛˇ", ["アーウィンマンゴー", "Irwin mango", "愛文芒果"], "specific", 0, 500, 530),
                c("盤子", "ㄆㄢˊ ㄗ˙", ["お皿", "plate", "盤子"], nil, 1, 500, 665),
                c("杯子", "ㄅㄟ ㄗ˙", ["カップ", "cup", "杯子"], nil, 2, 800, 400)]
    }
}

/// The catch scan (v10) from the shutter: the outlines come 0.25 s in, the names `namesAfter` s in (2.4 s: the pen
/// catches up; 6.0 s: the drawing ends first and the small light goes round). Replayed every `namesAfter + 5` s.
private struct ScanPreview: View {
    var namesAfter: Double
    @State private var vm = CaptureViewModel()
    @State private var round = 0

    var body: some View {
        CandidatePickerView(vm: vm, scanning: vm.step == .processing)
            .id(round)
            .task(id: round) {
                await play()
                try? await Task.sleep(for: .seconds(5))
                round += 1
            }
    }

    private func play() async {
        NativeAPI.targetLanguage = "zh-TW"
        let session = CatchScanSession()
        vm.photo = ScanFixtures.photo
        vm.objects = []
        vm.candidates = []
        vm.scan = session
        vm.step = .processing
        try? await Task.sleep(for: .milliseconds(250))
        session.setOutlines(ScanFixtures.outlines, at: Date())
        try? await Task.sleep(for: .seconds(max(0, namesAfter - 0.25)))
        let found = ScanFixtures.candidates()
        var objects = CatchObject.build(candidates: found, masks: nil, photoSize: ScanFixtures.size)
        // The instances under each thing and the tags' places inside them, as `CatchObject.build` finds them from
        // Vision's mask on a phone.
        for k in objects.indices {
            objects[k].instance = k + 1
            if let a = ScanFixtures.anchors[k + 1] { objects[k].anchor = a }
        }
        vm.objects = objects
        session.setNames(objects, at: Date())
        vm.candidates = found
        vm.step = .select
    }
}

/// A made-up photo (sky + ground + a round "mango") and its lifted subject, the same size,
/// because the Vision cut-out does not run on the simulator.
enum PreviewFixtures {
    static let size = CGSize(width: 900, height: 900)

    static let photo: UIImage = UIGraphicsImageRenderer(size: size).image { ctx in
        let c = ctx.cgContext
        let colors = [UIColor(red: 0.55, green: 0.78, blue: 0.95, alpha: 1).cgColor,
                      UIColor(red: 0.93, green: 0.88, blue: 0.78, alpha: 1).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        UIColor(red: 0.62, green: 0.48, blue: 0.36, alpha: 1).setFill()
        c.fill(CGRect(x: 0, y: size.height * 0.68, width: size.width, height: size.height * 0.32))
        drawSubject(in: c)
    }

    static let subject: UIImage = {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in drawSubject(in: ctx.cgContext) }
    }()

    private static func drawSubject(in c: CGContext) {
        UIColor(red: 1, green: 0.72, blue: 0.16, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 250, y: 300, width: 400, height: 330))
        UIColor(red: 0.95, green: 0.45, blue: 0.2, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 470, y: 330, width: 150, height: 120))
        UIColor(red: 0.2, green: 0.55, blue: 0.25, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 420, y: 250, width: 110, height: 70))
    }

    /// The owner's desk (2026-10-15): a tablet in the middle with a stylus lying on it, a cup top right and a box of
    /// tissues bottom left, drawn as the AI's boxes describe them (`PickerPreview.deskRows`), portrait like a phone photo.
    static let deskSize = CGSize(width: 900, height: 1200)

    static let deskPhoto: UIImage = UIGraphicsImageRenderer(size: deskSize).image { ctx in
        let c = ctx.cgContext
        UIColor(red: 0.78, green: 0.66, blue: 0.5, alpha: 1).setFill()
        c.fill(CGRect(origin: .zero, size: deskSize))
        // The tablet: a dark slab with a lighter screen.
        UIColor(red: 0.16, green: 0.17, blue: 0.2, alpha: 1).setFill()
        c.addPath(UIBezierPath(roundedRect: CGRect(x: 150, y: 300, width: 600, height: 600), cornerRadius: 36).cgPath)
        c.fillPath()
        UIColor(red: 0.3, green: 0.36, blue: 0.46, alpha: 1).setFill()
        c.fill(CGRect(x: 185, y: 335, width: 530, height: 530))
        // The stylus lying across the screen.
        c.saveGState()
        c.translateBy(x: 450, y: 445)
        c.rotate(by: -0.12)
        UIColor(white: 0.93, alpha: 1).setFill()
        c.addPath(UIBezierPath(roundedRect: CGRect(x: -150, y: -11, width: 300, height: 22), cornerRadius: 11).cgPath)
        c.fillPath()
        c.restoreGState()
        // The cup, top right, with its handle.
        UIColor(red: 0.95, green: 0.95, blue: 0.92, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 700, y: 170, width: 160, height: 160))
        UIColor(red: 0.45, green: 0.3, blue: 0.2, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 725, y: 195, width: 110, height: 110))
        // The tissue box, bottom left.
        UIColor(red: 0.98, green: 0.98, blue: 0.97, alpha: 1).setFill()
        c.addPath(UIBezierPath(roundedRect: CGRect(x: 60, y: 950, width: 270, height: 180), cornerRadius: 14).cgPath)
        c.fillPath()
        UIColor(red: 0.85, green: 0.6, blue: 0.65, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: 150, y: 990, width: 90, height: 40))
    }

    /// The subject cropped to its bounds, like the saved sticker.
    static let subjectCropped: UIImage = {
        // cgImage is in pixels (the renderer draws at screen scale), so scale the point rect.
        let s = subject.scale
        let rect = CGRect(x: 240 * s, y: 240 * s, width: 420 * s, height: 400 * s)
        guard let cg = subject.cgImage?.cropping(to: rect) else { return subject }
        return UIImage(cgImage: cg, scale: s, orientation: .up)
    }()
}

/// The words on the photo with made-up suggestions (two objects; the first has other names): the mango's
/// names sit on the mango, the plate's below it.
private struct PickerPreview: View {
    var learning: String = "zh-TW"
    /// Film v6 "D": the mango's three ways to say it open by themselves (`-uiPreview variants`), the mango as a cut-out.
    var autoOpen: Bool = false
    /// `-uiPreview choose`: the choose screen stays open — every name's register tag and the field to type a word.
    var holdOpen: Bool = false
    /// `-uiPreview typed`: ボクサーパンツ typed under the photo — the choose screen opens on the names found (never straight
    /// on to the catch), each with its register tag, the everyday 內褲 first.
    var typed: Bool = false
    /// `-uiPreview waitsearch` / `waitsearch-choose`: a word typed under the photo (or on the choose screen) is being
    /// looked up — the box's light runs round it (`waitBeam`, owner 2026-11-24).
    var lookingUp: Bool = false
    /// `-uiPreview picker4` / `picker4-nopos`: the owner's desk with four things (2026-10-15), with the AI's boxes
    /// (`placed`: every tag on its own thing) or without any position (`unplaced`: the tags spread over the photo
    /// instead of one pile in the middle, and the developer log notes it).
    enum Desk { case placed, unplaced }
    var desk: Desk? = nil
    @State private var vm = CaptureViewModel()

    /// The desk's four things: headword, zhuyin, label in ja / en / zh-TW, `box_2d` ([ymin, xmin, ymax, xmax], 0–1000
    /// of the photo) as the AI draws them round the shapes of `PreviewFixtures.deskPhoto`.
    private var deskRows: [(String, String, [String], [Double])] {
        [("平板", "ㄆㄧㄥˊ ㄅㄢˇ", ["タブレット", "tablet", "平板"], [250, 167, 750, 833]),
         ("杯子", "ㄅㄟ ㄗ˙", ["コップ", "cup", "杯子"], [142, 778, 275, 956]),
         ("觸控筆", "ㄔㄨˋ ㄎㄨㄥˋ ㄅㄧˇ", ["スタイラス", "stylus", "觸控筆"], [350, 333, 392, 667]),
         ("衛生紙", "ㄨㄟˋ ㄕㄥ ㄓˇ", ["ティッシュ", "tissue", "衛生紙"], [792, 67, 942, 367])]
    }

    /// headword, reading, meaning in ja / en / zh-TW, distinction in ja / en / zh-TW, register, group
    private typealias Row = (String, String, [String], [String], String?, Int)

    private var rows: [Row] {
        switch learning {
        case "ja":
            return [("マンゴー", "", ["マンゴー", "mango", "芒果"], ["ふだんの言い方", "the everyday word", "日常說法"], "common", 0),
                    ("アップルマンゴー", "", ["アップルマンゴー", "apple mango", "蘋果芒果"], ["品種の名前", "a variety", "品種名稱"], "specific", 0),
                    ("皿", "さら", ["皿", "plate", "盤子"], ["", "", ""], nil, 1)]
        case "en":
            return [("mango", "", ["マンゴー", "mango", "芒果"], ["ふだんの言い方", "the everyday word", "日常說法"], "common", 0),
                    ("Irwin mango", "", ["アーウィンマンゴー", "Irwin mango", "愛文芒果"], ["品種の名前", "a variety", "品種名稱"], "specific", 0),
                    ("plate", "", ["お皿", "plate", "盤子"], ["", "", ""], nil, 1)]
        default:
            return [("芒果", "ㄇㄤˊ ㄍㄨㄛˇ", ["マンゴー", "mango", "芒果"], ["ふだんの言い方", "the everyday word", "日常說法"], "common", 0),
                    ("愛文芒果", "ㄞˋ ㄨㄣˊ ㄇㄤˊ ㄍㄨㄛˇ", ["アーウィンマンゴー", "Irwin mango", "愛文芒果"], ["品種の名前", "a variety", "品種名稱"], "specific", 0),
                    ("檨仔", "ㄙㄨㄟˋ ㄚˇ", ["マンゴー（台湾語由来）", "mango (from Taiwanese)", "芒果（台語）"], ["年配の人の言い方", "older people's word", "長輩的說法"], "casual", 0),
                    ("盤子", "ㄆㄢˊ ㄗ˙", ["お皿", "plate", "盤子"], ["", "", ""], nil, 1)]
        }
    }

    var body: some View {
        CandidatePickerView(vm: vm, scanning: false, autoOpen: autoOpen, holdOpen: holdOpen)
            .onAppear {
                NativeAPI.targetLanguage = learning
                let i = L10n.lang == "en" ? 1 : L10n.lang == "zh-TW" ? 2 : 0
                if let desk {
                    vm.photo = PreviewFixtures.deskPhoto
                    vm.candidates = deskRows.enumerated().map { n, r in
                        // As an answer without `point` / `box_2d` decodes: the middle as a stand-in, not a position.
                        let placed = desk == .placed
                        var c = Candidate(kind: "object", headword: r.0, zhuyin: r.1, pinyin: "", meaningJa: r.2[i],
                                          pos: NativeAPI.defaultPos,
                                          point: placed ? [(r.3[1] + r.3[3]) / 2, (r.3[0] + r.3[2]) / 2] : [500, 500],
                                          confidence: 0.9, alternatives: [], register: "common", group: n)
                        c.objectLabel = r.2[i]
                        c.box = placed ? r.3 : nil
                        c.positioned = placed
                        return c
                    }
                    vm.objects = CatchObject.build(candidates: vm.candidates, masks: nil, photoSize: PreviewFixtures.deskSize)
                    if let note = CatchObject.placementNote(vm.objects) { DevLog.shared.add("tags", note) }
                    // As the camera flow brings the tags up on the simulator (no Vision outlines): the catch scan
                    // reveals each one where it sits.
                    let session = CatchScanSession()
                    session.setOutlines([], at: Date())
                    session.setNames(vm.objects, at: Date())
                    vm.scan = session
                    vm.step = .select
                    return
                }
                vm.photo = PreviewFixtures.photo
                vm.candidates = rows.map { r in
                    Candidate(kind: "object", headword: r.0, zhuyin: r.1, pinyin: "", meaningJa: r.2[i], pos: NativeAPI.defaultPos,
                              point: r.5 == 0 ? [500, 500] : [500, 820], confidence: 0.9, alternatives: [],
                              distinction: r.3[i], register: r.4, group: r.5)
                }
                if autoOpen {
                    // The mango's Vision cut-out, as a phone would have it (the simulator has no Vision cut-out).
                    let box = CGRect(x: 240.0 / 900, y: 240.0 / 900, width: 420.0 / 900, height: 400.0 / 900)
                    vm.objects = CatchObject.build(candidates: vm.candidates, masks: nil, photoSize: PreviewFixtures.size).map { o in
                        guard o.id == 0 else { return o }
                        return CatchObject(id: o.id, words: o.words, point: o.point, box: box,
                                           anchor: CGPoint(x: box.midX, y: box.midY), cut: PreviewFixtures.subjectCropped)
                    }
                }
                if typed {
                    // ボクサーパンツ typed (owner 2026-10-15): 內褲 the everyday word at the top, then the narrower names.
                    let found: [(String, String, [String], String?)] = [
                        ("平口褲", "ㄆㄧㄥˊ ㄎㄡˇ ㄎㄨˋ", ["ボクサーパンツ", "boxer briefs", "平口褲"], "specific"),
                        ("內褲", "ㄋㄟˋ ㄎㄨˋ", ["下着", "underwear", "內褲"], "common"),
                        ("四角褲", "ㄙˋ ㄐㄧㄠˇ ㄎㄨˋ", ["トランクス", "boxer shorts", "四角褲"], "specific"),
                    ]
                    vm.typedCandidates = NameRegister.finalized(found.map { f in
                        Candidate(kind: "object", headword: f.0, zhuyin: f.1, pinyin: "", meaningJa: f.2[i], pos: NativeAPI.defaultPos,
                                  point: [500, 500], confidence: 0.9, alternatives: [], register: f.3)
                    })
                    vm.typedQuery = ["ボクサーパンツ", "boxer briefs", "平口褲"][i]
                }
                vm.step = .select
            }
            .task {
                if lookingUp {
                    // The lookup never answers here: the light keeps running for the screenshots.
                    try? await Task.sleep(for: .milliseconds(holdOpen ? 1600 : 400))
                    vm.isLookingUp = true
                    try? await Task.sleep(for: .seconds(1))
                    UIReady.mark("preview")
                    return
                }
                guard typed else { return }
                // As a lookup does when its words come (`CaptureViewModel.search`): the choose screen opens on them.
                try? await Task.sleep(for: .milliseconds(500))
                vm.typedRound += 1
                // The card's rows have come in.
                try? await Task.sleep(for: .seconds(1.6))
                UIReady.mark("preview")
            }
    }
}

/// The celebration after a word is tapped: the cut-out sticker on the blurred photo (or, without a cut-out,
/// the photo as a white-edged card), the word and 「図鑑に追加」. Replayed every 7 seconds.
private struct CelebrationPreview: View {
    var withCutout: Bool = true
    /// Seconds between replays (the GET moment hands over at 3.0 s; here it then simply holds).
    var replay: Double = 7
    /// `-uiPreview get-again`: the mango is in the dex already (caught 12 days ago in 台北, met once since): the same
    /// moment says 「また会えた！」 with 「再会 3回目」 and when and where it was first caught.
    var again: Bool = false
    @State private var vm = CaptureViewModel()
    @State private var round = 0

    var body: some View {
        CatchCelebrationView(vm: vm, onAdd: { true })
            .id(round)
            .onAppear {
                NativeAPI.targetLanguage = "zh-TW"
                vm.photo = PreviewFixtures.photo
                vm.cutout = withCutout ? PreviewFixtures.subjectCropped : nil
                vm.picked = Candidate(kind: "object", headword: "芒果", zhuyin: "ㄇㄤˊ ㄍㄨㄛˇ", pinyin: "mángguǒ",
                                      meaningJa: L10n.lang == "en" ? "mango" : L10n.lang == "zh-TW" ? "芒果" : "マンゴー",
                                      pos: NativeAPI.defaultPos, point: [500, 500], confidence: 0.9, alternatives: [],
                                      distinction: L10n.lang == "en" ? "the everyday word" : L10n.lang == "zh-TW" ? "日常說法" : "ふだんの言い方")
                if again {
                    vm.owned = OwnedWord(stickerId: "again", wordId: "w-again", headword: "芒果",
                                         meaningJa: L10n.lang == "en" ? "mango" : L10n.lang == "zh-TW" ? "芒果" : "マンゴー",
                                         readingZhuyin: "ㄇㄤˊ ㄍㄨㄛˇ", pinyin: "mángguǒ", cutoutUrl: nil, encounterCount: 2,
                                         takenAt: SupabaseDate.string(Date().addingTimeInterval(-12 * 86_400)),
                                         locationName: L10n.lang == "en" ? "Taipei" : "台北")  // l10n-ignore (place name)
                }
                vm.step = .celebrate
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(replay))
                    round += 1
                }
            }
    }
}

/// Film v6's finale in the 図鑑 (`-uiPreview landing`): three drinks caught, 果汁 (No.004) lands — the page rises, the
/// sticker flies into its square, NEW, the counters roll, the next shadow's ring and the goal toast (あと1語).
/// `-uiPreview landing-again`: 咖啡, caught before, is met again — the same flight and impact into its own square,
/// without NEW, counters or toast. Replayed every 6.5 s.
private struct LandingPreview: View {
    var again: Bool = false
    /// A dex of about 230 words, as the owner's (`-uiPreview landing-many`).
    var many: Bool = false
    @Environment(DexStore.self) private var dex
    @Environment(AppRouter.self) private var router
    @State private var round = 0

    private static func cutout(_ body: UIColor, _ top: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 300, height: 420), format: format).image { ctx in
            let c = ctx.cgContext
            body.setFill()
            c.addPath(UIBezierPath(roundedRect: CGRect(x: 50, y: 90, width: 200, height: 320), cornerRadius: 34).cgPath)
            c.fillPath()
            top.setFill()
            c.addPath(UIBezierPath(roundedRect: CGRect(x: 36, y: 60, width: 228, height: 52), cornerRadius: 18).cgPath)
            c.fillPath()
            UIColor(white: 1, alpha: 0.35).setFill()
            c.fill(CGRect(x: 78, y: 130, width: 22, height: 240))
        }
    }

    private static func sticker(_ id: String, _ head: String, _ zy: String, _ meaning: String, image: UIImage, ago: Double) -> Sticker? {
        let path = "preview/landing-\(id).png"
        ImageCache.shared.set(image, for: path)
        let json = #"{"id":"w\#(id)","headword":"\#(head)","reading_zhuyin":"\#(zy)","meaning_ja":"\#(meaning)"}"#
        guard let word = try? JSONDecoder().decode(Word.self, from: Data(json.utf8)) else { return nil }
        return Sticker(id: id, wordId: "w\(id)", objectImageUrl: path, cutoutImageUrl: path, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date().addingTimeInterval(-ago), captureType: "photo", word: word)
    }

    private static let juice = cutout(UIColor(red: 1, green: 0.62, blue: 0.12, alpha: 1), UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1))

    private static let coffee = cutout(UIColor(red: 0.35, green: 0.22, blue: 0.15, alpha: 1), .white)

    /// The juice cut-out at a camera cut-out's size (the landing preview's own is 300 × 420).
    private static let bigJuice: UIImage = {
        let small = juice
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1260), format: format).image { _ in
            small.draw(in: CGRect(x: 0, y: 0, width: 900, height: 1260))
        }
    }()

    /// About 230 words caught across the catalog's categories (every third catalog word), each with a cut-out.
    private static let manyCaught: [Sticker] = {
        let colors: [(UIColor, UIColor)] = [
            (UIColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1), .white),
            (UIColor(red: 0.85, green: 0.3, blue: 0.3, alpha: 1), UIColor(white: 0.9, alpha: 1)),
            (UIColor(red: 0.3, green: 0.7, blue: 0.4, alpha: 1), UIColor(white: 0.3, alpha: 1)),
            (UIColor(red: 0.6, green: 0.45, blue: 0.8, alpha: 1), .white),
            (UIColor(red: 0.95, green: 0.75, blue: 0.2, alpha: 1), UIColor(white: 0.2, alpha: 1)),
            (UIColor(red: 0.5, green: 0.5, blue: 0.55, alpha: 1), .white),
        ]
        // Small, as the dex's squares draw their copies decoded at the square's size (`ImageCache.kept`): 230 full ones
        // would not fit in the picture cache and the squares would stand empty.
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = 1
        let images = colors.map { c in
            let big = cutout(c.0, c.1)
            return UIGraphicsImageRenderer(size: CGSize(width: 180, height: 252), format: format).image { _ in
                big.draw(in: CGRect(x: 0, y: 0, width: 180, height: 252))
            }
        }
        let items = DexCatalog.allItems.filter { $0.zh != "果汁" && $0.zh != "茶" && $0.zh != "咖啡" && $0.zh != "珍珠奶茶" }
        var out: [Sticker] = []
        for (i, item) in items.enumerated() where i % 3 == 0 && out.count < 228 {
            let zy = Array(item.zh).map { ZhuyinLayout.isHan($0) ? "ㄇㄚˇ" : "" }.filter { !$0.isEmpty }.joined(separator: " ")
            if let s = sticker("l-many-\(i)", item.zh, zy, item.en, image: images[i % images.count], ago: 5000 + Double(i) * 600) {
                out.append(s)
            }
        }
        return out
    }()

    private static let caught: [Sticker] = [
        sticker("l-tea", "茶", "ㄔㄚˊ", "tea", image: cutout(UIColor(red: 0.78, green: 0.45, blue: 0.2, alpha: 1), .white), ago: 3000),
        sticker("l-coffee", "咖啡", "ㄎㄚ ㄈㄟ", "coffee", image: coffee, ago: 2000),
        sticker("l-bubble", "珍珠奶茶", "ㄓㄣ ㄓㄨ ㄋㄞˇ ㄔㄚˊ", "bubble tea",
                image: cutout(UIColor(red: 0.84, green: 0.66, blue: 0.48, alpha: 1), UIColor(red: 0.3, green: 0.2, blue: 0.15, alpha: 1)), ago: 1000),
    ].compactMap { $0 }

    var body: some View {
        ZStack {
            DexView().id(round)
            if let l = router.landing { CatchLandingOverlay(controller: l) }
        }
        .task(id: round) {
            await play()
            try? await Task.sleep(for: .seconds(6.5))
            round += 1
        }
    }

    private func play() async {
        NativeAPI.targetLanguage = "zh-TW"
        if again {
            await playAgain()
            return
        }
        let image = many ? Self.bigJuice : Self.juice
        guard let new = Self.sticker("local-preview-\(round)", "果汁", "ㄍㄨㄛˇ ㄓ", "juice", image: image, ago: 0) else { return }
        dex.stickers = [new] + Self.caught + (many ? Self.manyCaught : [])
        dex.hasLoaded = true
        try? await Task.sleep(for: .milliseconds(200))
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.size ?? CGSize(width: 393, height: 852)
        let box = Film6.stickerSize(aspect: image.size.width / image.size.height, screen: screen, get: true)
        router.catchStar = CatchStar(center: CGPoint(x: screen.width / 2, y: Film6.y(Film6.getPosY, screen.height)),
                                     size: box.width, k: 1, image: image, box: box)
        CatchLanding.land(stickerId: new.id, router: router, calm: false,
                          goal: CatchGoal.make(headword: "果汁", stickers: dex.stickers, lang: "zh-TW"))
        UIReady.mark("preview")
    }

    /// A re-encounter of 咖啡: the dex as it was (no new entry), the sticker flies from the GET stage into 咖啡's square.
    private func playAgain() async {
        dex.stickers = Self.caught
        dex.hasLoaded = true
        try? await Task.sleep(for: .milliseconds(200))
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.size ?? CGSize(width: 393, height: 852)
        let box = Film6.stickerSize(aspect: Self.coffee.size.width / Self.coffee.size.height, screen: screen, get: true)
        router.catchStar = CatchStar(center: CGPoint(x: screen.width / 2, y: Film6.y(Film6.getPosY, screen.height)),
                                     size: box.width, k: 1, image: Self.coffee, box: box)
        CatchLanding.land(stickerId: "l-coffee", router: router, calm: false, alreadyCaught: true)
        UIReady.mark("preview")
    }
}

/// The tab bar over the home album's paper, over a map-like ground and over the camera's dark machine, with the raised
/// camera disc (`-uiPreview tabbar`, owner 2026-10-25).
/// The first guide over the real tab bar: its camera disc lit, the finger tapping it, the four steps on the card.
private struct TourPreview: View {
    let step: TourStep
    @State private var tab: AppTab = .home

    var body: some View {
        ZStack(alignment: .bottom) {
            HomeBackground()
            CapsuleTabBar(selection: $tab, onCamera: false)
                .frame(height: 90)
                .padding(.bottom, 4)
        }
        .overlayPreferenceValue(TourAnchorKey.self) { anchors in
            TourLayer(step: step, anchors: anchors, onNext: {}, onSkip: {})
        }
    }
}

/// One of the 図鑑's view steps of the first tour over the real dex: its bar with 次へ, and the next view's button lit.
private struct DexTourPreview: View {
    @Environment(AppRouter.self) private var router
    @Environment(DexStore.self) private var dex
    let step: TourStep

    var body: some View {
        DexView(start: step == .dexMap ? .map : step == .dexCover ? .cover : .grid)
            .overlayPreferenceValue(TourAnchorKey.self) { anchors in
                TourLayer(step: step, anchors: anchors, onNext: {}, onSkip: {}, onEnd: {}, onBack: {})
            }
            .onAppear { router.tour = step }
            .task {
                // A few words to look at (the cards' photo row, the map's day with its pins and timeline).
                dex.stickers = step == .dexMap ? MapPreview.stickers : CarouselPreview.stickers
                dex.hasLoaded = true
                try? await Task.sleep(for: .milliseconds(800))
                UIReady.mark("preview")
            }
    }
}

/// The tour's last look: the sample word's forgetting curve with its story of three reviews (owner 2026-10-29), its card
/// over it (`-uiPreview tour-curve`).
private struct CurveTourPreview: View {
    @Environment(ReviewStore.self) private var store

    private var sticker: Sticker {
        SampleSticker.make(reader: L10n.lang, takenAt: Date()) ?? practised
    }

    private var practised: Sticker {
        ImageCache.shared.set(PreviewFixtures.photo, for: "preview/review.jpg")
        let w: [String: Any] = ["id": "rq", "headword": "芒果", "reading_zhuyin": "ㄇㄤˊ ㄍㄨㄛˇ", "language": "zh-TW",  // l10n-ignore (target-language data)
                                "meaning_ja": L10n.lang == "en" ? "mango" : "マンゴー"]  // l10n-ignore (preview data)
        let data = (try? JSONSerialization.data(withJSONObject: w)) ?? Data()
        let word = try? JSONDecoder().decode(Word.self, from: data)
        return Sticker(id: "review", wordId: "rq", objectImageUrl: "preview/review.jpg", cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var body: some View {
        ZStack(alignment: .top) {
            AppBackground()
            Color.black.opacity(0.32).ignoresSafeArea()
            ForgettingCurveSheet(sticker: sticker, store: store, onReviewNow: {}, onClose: {}, guided: true)
                .frame(maxHeight: 470)
                .background(Theme.card, in: .rect(cornerRadius: 32, style: .continuous))
                .tourAnchor(.memoryCurve)
                .padding(.horizontal, 16)
                .padding(.top, 48)
        }
        .overlayPreferenceValue(TourAnchorKey.self) { anchors in
            TourLayer(step: .memoryCurve, anchors: anchors, onNext: {}, onSkip: {})
        }
    }
}

private struct TabBarPreview: View {
    @State private var home: AppTab = .home
    @State private var dex: AppTab = .dex
    @State private var camera: AppTab = .camera

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                HomeBackground().frame(height: 150)
                CapsuleTabBar(selection: $home, onCamera: false).padding(.bottom, 8)
            }
            ZStack {
                LinearGradient(colors: [Color(hex: 0xE9F1DE), Color(hex: 0xD5E6EE)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 150)
                CapsuleTabBar(selection: $dex, onCamera: false).padding(.bottom, 8)
            }
            ZStack {
                Theme.navyDeep.frame(height: 150)
                CapsuleTabBar(selection: $camera, onCamera: true).padding(.bottom, 8)
            }
            Spacer()
        }
        .background(AppBackground())
    }
}
/// 「表示する写真」: the sheet's grid with original, cut-out and selfie, the cut-out chosen.
private struct HeroPickerPreview: View {
    private static let sticker: Sticker = {
        ImageCache.shared.set(PreviewFixtures.photo, for: "preview/hero-object.jpg")
        ImageCache.shared.set(PreviewFixtures.subject, for: "preview/hero-cutout.png")
        let selfie = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { ctx in
            UIColor(red: 0.98, green: 0.86, blue: 0.78, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            UIColor(red: 0.45, green: 0.32, blue: 0.25, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 190, y: 120, width: 220, height: 260))
        }
        ImageCache.shared.set(selfie, for: "preview/hero-selfie.jpg")
        var s = Sticker(id: "hero", wordId: "w", objectImageUrl: "preview/hero-object.jpg",
                        cutoutImageUrl: "preview/hero-cutout.png", selfieImageUrl: "preview/hero-selfie.jpg",
                        caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: nil)
        s.heroRole = "cutout"
        return s
    }()

    /// `-uiPreview waithero`: this tile is being set as the page's photo (the light runs round it, owner 2026-11-24).
    var saving: String? = nil

    var body: some View {
        HeroPhotoPickerSheet(sticker: Self.sticker, onPick: { _ in }, previewSaving: saving)
            .padding(.top, 60)
    }
}
/// The milestone celebration (day count, confetti, photos fanning out).
private struct MemorialPreview: View {
    private static let photos: [String] = (0..<7).map { i in
        let path = "preview/memorial-\(i).jpg"
        let img = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 380)).image { ctx in
            let h = CGFloat(i) / 7
            UIColor(hue: h, saturation: 0.35, brightness: 0.95, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 380))
            UIColor(hue: h, saturation: 0.7, brightness: 0.75, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 70, y: 90, width: 160, height: 150))
        }
        ImageCache.shared.set(img, for: path)
        return path
    }

    var body: some View {
        MemorialReveal(n: 30, words: 48, photos: Self.photos) {}
            .statusBarTone(.light)  // as MemorialAlbumView sets it over the reveal
    }
}
/// The praise after a catch (`PraiseCelebrationView`), from a made-up standing.
private struct PraisePreview: View {
    let kind: PraiseMoment.Kind

    var body: some View {
        let standing = MyStanding(words: .init(rank: 4, total: 120, topPercent: 4, count: 86),
                                  activeDays: nil,
                                  retention: .init(rank: 2, total: 120, topPercent: 2, count: 86, active: 30, days: 35),
                                  category: nil, firstCatcher: kind == .firstCatcher)
        let options = PraiseMoment.options(standing: standing, headword: "芒果", totalWords: 86, start: nil,  // l10n-ignore (target word)
                                           image: PreviewFixtures.subject)
        if let moment = options.first(where: { $0.kind == kind }) {
            PraiseCelebrationView(moment: moment) {}
                .uiReady("preview")
        }
    }
}

/// The App Store rating sheet (`requestReview`) over the dex, as it comes after the catch that follows a praise.
private struct ReviewAskPreview: View {
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        AppBackground()
            .task {
                try? await Task.sleep(for: .milliseconds(800))
                requestReview()
                try? await Task.sleep(for: .seconds(2))
                UIReady.mark("preview")
            }
    }
}

/// The dex slide view (white cards on a ring in the pale blue room), opened on the second card.
private struct CarouselPreview: View {
    fileprivate static let stickers: [Sticker] = {
        let words = [("芒果", "マンゴー"), ("咖啡", "コーヒー"), ("雨傘", "傘"), ("盤子", "お皿"), ("花", "花"), ("麵包", "パン")]
        return words.enumerated().compactMap { i, w -> Sticker? in
            let json = #"{"id":"cw\#(i)","headword":"\#(w.0)","meaning_ja":"\#(w.1)"}"#
            guard let word = try? JSONDecoder().decode(Word.self, from: Data(json.utf8)) else { return nil }
            let path = "preview/carousel-\(i).jpg"
            let img = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { ctx in
                let hue = CGFloat(i) / 6
                UIColor(hue: hue, saturation: 0.4, brightness: 0.93, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
                UIColor(hue: hue, saturation: 0.7, brightness: 0.72, alpha: 1).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 150, y: 150, width: 300, height: 300))
            }
            ImageCache.shared.set(img, for: path)
            return Sticker(id: "c\(i)", wordId: "w", objectImageUrl: path, cutoutImageUrl: nil, selfieImageUrl: nil,
                           caption: nil, locationName: i == 1 ? "台北" : nil,
                           takenAt: Date().addingTimeInterval(Double(-i) * 86400), captureType: "photo", word: word)
        }
    }()

    var body: some View {
        ZStack(alignment: .top) {
            DexGalleryBackdrop()
            DexCoverFlow(stickers: Self.stickers, onOpen: { _ in }, initialIndex: 1)
                .padding(.top, 118)
        }
    }
}

/// The word page's chunk / measure-word / related-word cards (web WordCard look), scrolled to the chunks.
private struct DetailPreview: View {
    /// The same word as each display language's reader would get it (notes written in their language).
    private static var notes: (meaning: String, translation: String, chunks: [String], places: [String], measure: String, related: [String]) {
        switch L10n.lang {
        case "en":
            return ("teppan noodles", "I want teppan noodles for breakfast.",
                    ["teppan noodles with mushroom sauce", "teppan noodles with black pepper sauce", "order teppan noodles"],
                    ["a breakfast shop", "a night market", "the school cafeteria", "a convenience store"],
                    "one serving (the most common measure word for dishes)",
                    ["Ordinary stir-fried noodles. 鐵板麵 is served sizzling on an iron plate with sauce poured over.",
                     "Pasta. 鐵板麵 is cheaper — a light meal sold at breakfast shops."])
        case "zh-TW":
            return ("鐵板上淋醬的麵", "",
                    ["蘑菇醬的鐵板麵", "黑胡椒醬的鐵板麵", "點一份鐵板麵"],
                    ["早餐店", "夜市", "學校餐廳", "便利商店"],
                    "一盤的量（數餐點最常用的量詞）",
                    ["一般的炒麵。鐵板麵是放在熱鐵板上再淋醬。", "比義大利麵便宜，是早餐店的輕食。"])
        default:
            return ("鉄板焼きそば", "朝ごはんに鉄板焼きそばが食べたい。",
                    ["マッシュルームソースの鉄板焼きそば", "黒胡椒ソースの鉄板焼きそば", "鉄板焼きそばを注文する"],
                    ["朝ごはんの店", "夜市", "学食", "コンビニ"],
                    "一皿分（料理を数える際の最も一般的な量詞）",
                    ["一般的な炒め麺。鐵板麵は鉄板の上でソースをかけて調理する点が異なる。",
                     "パスタ。鐵板麵はパスタより安価で、朝食店で提供される軽食という位置づけ。"])
        }
    }

    /// The prose sections (台湾メモ and the synonyms' difference; 発音のコツ・語源・覚え方 as older cards still carry them, never
    /// shown), several sentences each — the first is the owner's sentence that broke early on an iPad (2026-10-15).
    private static var prose: [String: String] {
        switch L10n.lang {
        case "en":
            return ["pronunciation_tips": "Say 鐵 in the third tone, low and dipping. However, in Taiwan, take care to keep each tone clear. The last syllable 麵 falls sharply!",
                    "etymology": "鐵 means iron (e.g. an iron plate). 板 is a board, and 麵 is noodles.",
                    "mnemonic": "Think of noodles sizzling on an iron board. The sound \"tiě\" is like a hot pan's hiss.",
                    "taiwan_note": "A breakfast-shop classic in Taiwan. Ask for black-pepper or mushroom sauce, and an egg on top. It comes sizzling, so wait a moment before you eat!",
                    "synonym_diff": "炒麵 is fried in a wok. 鐵板麵 comes on a hot iron plate with sauce poured over."]
        case "zh-TW":
            return ["pronunciation_tips": "「鐵」是三聲，先降再升。不過，在台灣要特別注意把每個聲調唸清楚。最後的「麵」是四聲，要往下降！",
                    "etymology": "「鐵」是金屬（例如：鐵板）。「板」是平板，「麵」是麵條。",
                    "mnemonic": "想像麵在熱鐵板上滋滋作響。「鐵」的聲音像熱鍋的聲音。",
                    "taiwan_note": "台灣早餐店的經典。可以選黑胡椒醬或蘑菇醬，再加一顆蛋。端上來時還在滋滋作響，小心燙！",
                    "synonym_diff": "炒麵是在鍋裡炒的。鐵板麵是放在熱鐵板上，再淋上醬汁。"]
        default:
            return ["pronunciation_tips": "「鐵」は3声で、低く下げてから上げます。ただし、台湾では声調をしっかりと意識しましょう。最後の「麵」は4声で、すとんと下げます！",
                    "etymology": "「鐵」は鉄（例：鉄板）のことです。「板」は板、「麵」は麺を表します。",
                    "mnemonic": "熱い鉄板の上で麺がジュウジュウ鳴る様子を思い浮かべましょう。「tiě」の音は鉄板の音に似ています。",
                    "taiwan_note": "台湾の朝食店の定番です。黒胡椒ソースかマッシュルームソースを選び、目玉焼きをのせることもできます。ジュウジュウと音を立てて出てくるので、やけどに気をつけましょう。朝の7時から行列ができる店もあります。",
                    "synonym_diff": "炒麵は中華鍋で炒めた麺です。鐵板麵は熱い鉄板にのせて、上からソースをかけます。"]
        }
    }

    /// The other usage patterns' examples, each with its label and the sentence it was written for (the third one's
    /// label was written for another sentence).
    private static var examples: (scene: String, extra: [[String: String]]) {
        switch L10n.lang {
        case "en":
            return ("Ordering at a breakfast shop", [
                ["zh": "這家的鐵板麵很好吃。", "ja": "The teppan noodles here are really good.", "scene": "Recommending a shop to a friend", "scene_for": "這家的鐵板麵很好吃！"],
                ["zh": "鐵板麵要加蛋嗎？", "ja": "Would you like an egg on your teppan noodles?", "scene": "When the clerk asks", "scene_for": "鐵板麵要加蛋嗎？"],
                ["zh": "我不要鐵板麵了。", "ja": "I don't want the teppan noodles anymore.", "scene": "Recommending a shop to a friend", "scene_for": "這家的鐵板麵很好吃。"],
            ])
        case "zh-TW":
            return ("在早餐店點餐時", [
                ["zh": "這家的鐵板麵很好吃。", "ja": "", "scene": "跟朋友推薦店家時", "scene_for": "這家的鐵板麵很好吃！"],
                ["zh": "鐵板麵要加蛋嗎？", "ja": "", "scene": "店員問你的時候", "scene_for": "鐵板麵要加蛋嗎？"],
                ["zh": "我不要鐵板麵了。", "ja": "", "scene": "跟朋友推薦店家時", "scene_for": "這家的鐵板麵很好吃。"],
            ])
        default:
            return ("朝ごはんの店で注文するとき", [
                ["zh": "這家的鐵板麵很好吃。", "ja": "この店の鉄板焼きそばはおいしい。", "scene": "友達に店をすすめるとき", "scene_for": "這家的鐵板麵很好吃！"],
                ["zh": "鐵板麵要加蛋嗎？", "ja": "鉄板焼きそばに卵をのせますか？", "scene": "店員に聞かれたとき", "scene_for": "鐵板麵要加蛋嗎？"],
                ["zh": "我不要鐵板麵了。", "ja": "もう鉄板焼きそばはいらない。", "scene": "友達に店をすすめるとき", "scene_for": "這家的鐵板麵很好吃。"],
            ])
        }
    }

    private static func sticker(withProse: Bool, withExamples: Bool = false) -> Sticker {
        let n = notes
        var extras: [String: Any] = [
                "explain_lang": L10n.lang,
                "usage_chunks": [
                    ["parts": [["text": "蘑菇", "pos": "N"], ["text": "鐵板麵", "pos": "N"]], "ja": n.chunks[0]],
                    ["parts": [["text": "黑胡椒", "pos": "N"], ["text": "鐵板麵", "pos": "N"]], "ja": n.chunks[1]],
                    ["parts": [["text": "點", "pos": "V"], ["text": "鐵板麵", "pos": "N"]], "ja": n.chunks[2]],
                    // Every kind of block, so the legend under the chunks shows all five (owner 2026-10-15: the English
                    // legend wrapped inside its labels).
                    // 早餐店 is swappable (C5: another place changes where it is ordered) — ChunkWheelTests opens the wheel
                    // on it. (蘑菇＋鐵板麵 is one word by C7, so its blocks are not buttons.)
                    ["parts": [["text": "在", "pos": "P"],
                               ["text": "早餐店", "pos": "N", "slot": true, "ja": n.places[0],
                                "alts": [["text": "夜市", "ja": n.places[1]], ["text": "學校餐廳", "ja": n.places[2]], ["text": "便利商店", "ja": n.places[3]]]],
                               ["text": "點", "pos": "V"], ["text": "鐵板麵", "pos": "N"]],
                     "ja": L10n.lang == "en" ? "order teppan noodles at a breakfast shop" : L10n.lang == "zh-TW" ? "在早餐店點鐵板麵" : "朝ごはんの店で鉄板焼きそばを注文する"],
                    ["parts": [["text": "鐵板麵", "pos": "N"], ["text": "很", "pos": "Adv"], ["text": "香", "pos": "Vs"]],
                     "ja": L10n.lang == "en" ? "teppan noodles smell great" : L10n.lang == "zh-TW" ? "鐵板麵很香" : "鉄板焼きそばはいい香り"],
                ],
                "measure_words": [["word": "份", "zhuyin": "ㄈㄣˋ", "note": n.measure]],
                "related_words": [
                    ["word": "炒麵", "kind": "syn", "reading": "ㄔㄠˇ ㄇㄧㄢˋ", "note": n.related[0]],
                    ["word": "義大利麵", "kind": "rel", "reading": "ㄧˋ ㄉㄚˋ ㄌㄧˋ ㄇㄧㄢˋ", "note": n.related[1]],
                ],
        ]
        if withProse { for (k, v) in prose { extras[k] = v } }
        if withExamples {
            let ex = examples
            extras["example_scene"] = ex.scene
            extras["example_scene_for"] = "早餐我想吃鐵板麵。"
            extras["example_pattern_count"] = 4
            extras["examples_extra"] = ex.extra
        }
        let obj: [String: Any] = [
            "id": "w-teppan", "headword": "鐵板麵", "language": "zh-TW", "reading_zhuyin": "ㄊㄧㄝˇ ㄅㄢˇ ㄇㄧㄢˋ", "meaning_ja": n.meaning,
            "part_of_speech": "名詞", "example_sentence": "早餐我想吃鐵板麵。", "example_translation": n.translation,
            "extras": extras,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        // Through the same reader-language filter as real cards.
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "detail", wordId: "w-teppan", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var focus: CardSection = .usageChunks
    var withProse: Bool = false
    var withExamples: Bool = false

    var body: some View {
        WordDetailView(sticker: Self.sticker(withProse: withProse, withExamples: withExamples), previewFocus: focus)
    }

    static var previewSticker: Sticker { sticker(withProse: false) }
}

/// The word page's prose sections (`-uiPreview tips`), scrolled to 台湾メモ: one sentence per row with the same spacing,
/// and no line under its sentences (owner 2026-10-15); 類義語 keeps its look. The card's old 語源 text is in its payload
/// and never shown (the section is gone). 台湾メモ is switched on first (shown on a new card since 1.0.1; a saved choice may hide it).
private struct TipsPreview: View {
    init() {
        CardPrefsStore.shared.use("zh-TW")
        CardPrefsStore.shared.setVisible(.taiwanNote, true)
    }

    var body: some View {
        DetailPreview(focus: .taiwanNote, withProse: true)
    }
}

/// 「例文」 with every usage pattern's example, each with its situation label (`-uiPreview examples`); the third
/// pattern's label was written for another sentence and is not shown.
private struct ExamplesPreview: View {
    var body: some View {
        DetailPreview(focus: .example, withExamples: true)
    }
}

/// 「例文」 of a card as the server writes it now (`-uiPreview sunscreen`, production shape of 2026-10-15: `example_v` 3,
/// `example_scene` / `example_scene_for` on the main example, `examples_extra` items `{zh, ja, scene, scene_for, chunks}`):
/// 防曬乳 with its main example and one more, each with its short scene label right above it.
private struct SunscreenExamplesPreview: View {
    private func pick(_ ja: String, _ en: String, _ zh: String) -> String {
        L10n.lang == "en" ? en : L10n.lang == "zh-TW" ? zh : ja
    }

    private var sticker: Sticker {
        let main = "出門前記得擦防曬乳。"
        let extra = "這瓶防曬乳擦起來很清爽。"
        let obj: [String: Any] = [
            "id": "w-sunscreen", "headword": "防曬乳", "language": "zh-TW", "reading_zhuyin": "ㄈㄤˊ ㄕㄞˋ ㄖㄨˇ",
            "pinyin": "fángshàirǔ", "meaning_ja": pick("日焼け止め", "sunscreen", "防曬乳"), "part_of_speech": "N",
            "category_key": "body_care", "level": "TOCFL-3",
            "example_sentence": main,
            "example_translation": pick("出かける前に日焼け止めを塗るのを忘れないでね。", "Remember to put on sunscreen before you go out.", ""),
            "extras": [
                "explain_lang": L10n.lang,
                "example_v": 3,
                "example_pattern_count": 2,
                "example_scene": pick("出かける家族に声をかけるとき", "Reminding family as they head out", "提醒家人出門時"),
                "example_scene_for": main,
                "example_chunks": [["parts": [["text": "擦", "pos": "V"], ["text": "防曬乳", "pos": "N"]],
                                    "ja": pick("日焼け止めを塗る", "put on sunscreen", "擦防曬乳")]],
                "examples_extra": [[
                    "zh": extra,
                    "ja": pick("この日焼け止めは塗り心地がさっぱりしている。", "This sunscreen feels light on the skin.", ""),
                    "scene": pick("ドラッグストアで使い心地を話すとき", "Talking about how it feels at a drugstore", "在藥妝店聊使用感時"),
                    "scene_for": extra,
                    "chunks": [["parts": [["text": "擦起來", "pos": "V"], ["text": "很清爽", "pos": "Vs"]],
                                "ja": pick("塗るとさっぱりする", "feels light when applied", "擦起來很清爽")]],
                ] as [String: Any]],
            ] as [String: Any],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        // Through the same reader-language filter as real cards.
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "sunscreen", wordId: "w-sunscreen", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var body: some View {
        WordDetailView(sticker: sticker, previewFocus: .example)
    }
}

/// A catch whose save failed (`-uiPreview unsaved`): its word page says why (a connection that dropped, not 「offline」),
/// that the word stays in the dex as 「保存待ち」, and offers 「もう一度保存」 (nothing is sent in the preview).
private struct UnsavedWordPreview: View {
    /// `-uiPreview waitsave`: the catch is still being saved (「保存しています…」, the light round the photo) instead of
    /// waiting to be saved again.
    var saving: Bool = false
    @Environment(DexStore.self) private var dex

    private var sticker: Sticker {
        let obj: [String: Any] = [
            "id": "", "headword": "花束", "language": "zh-TW", "reading_zhuyin": "ㄏㄨㄚ ㄕㄨˋ", "pinyin": "huāshù",
            "meaning_ja": L10n.lang == "en" ? "bouquet" : L10n.lang == "zh-TW" ? "花束" : "花束", "part_of_speech": "N",
            "category_key": "plant",
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = try? JSONDecoder().decode(Word.self, from: data)
        ImageCache.shared.set(PreviewFixtures.photo, for: "preview/unsaved.jpg")
        return Sticker(id: DexStore.provisionalPrefix + "preview-unsaved", wordId: "", objectImageUrl: "preview/unsaved.jpg",
                       cutoutImageUrl: nil, selfieImageUrl: nil, caption: nil, locationName: nil, takenAt: Date(),
                       captureType: "photo", word: word)
    }

    var body: some View {
        let s = sticker
        WordDetailView(sticker: s)
            .onAppear {
                dex.stickers = [s]
                dex.hasLoaded = true
                guard !saving else { return }
                let reason = SaveFailure.message(for: CatchSaveError(stage: .save, underlying: APIError.connectionLost(-1005), uploads: nil))
                if let item = PendingQueue.shared.add(image: PreviewFixtures.photo, reason: reason, lat: nil, lng: nil) {
                    dex.previewUnsaved(s.id, pendingId: item.id)
                }
            }
    }
}

/// 設定 › 開発者 › アプリの情報 with the developer log (`-uiPreview devlog`): a dropped save, a decode failure and an example
/// shown without its label, as a failed catch writes them.
private struct DevLogPreview: View {
    init() {
        DevLog.shared.clear()
        DevLog.shared.add("example", "草莓蛋糕 「我買了一個草莓蛋糕。」: scene label without scene_for (example_v 2)")
        DevLog.shared.add("decode", "suggestWordCandidates: DecodingError keyNotFound candidates")
        DevLog.shared.add("save", SaveFailure.log(CatchSaveError(stage: .save, underlying: APIError.connectionLost(-1005),
                                                                 uploads: CatchUploads(object: "uid/1760500000000-object.jpg",
                                                                                       cutout: "uid/1760500000000-cutout.png", selfie: nil)),
                                                  headword: "花束"))
    }

    var body: some View {
        NavigationStack { AppInfoView() }
    }
}

/// A Japanese word (傘) and an English word (umbrella) as an English / Chinese / Japanese reader sees them —
/// to check each language's own sections and that every note is in the reader's language.
private struct LanguageCardPreview: View {
    enum Kind { case ja, en }
    let kind: Kind

    private var sticker: Sticker {
        let zh = L10n.lang == "zh-TW"
        let obj: [String: Any]
        switch kind {
        case .ja:
            obj = [
                "id": "w-kasa", "headword": "傘", "reading_zhuyin": "かさ", "pinyin": "kasa", "language": "ja",
                "meaning_ja": zh ? "雨傘" : "umbrella", "part_of_speech": "名詞",
                "example_sentence": "雨が降ってきたので、傘をさしました。",
                "example_translation": zh ? "因為開始下雨了，所以撐了傘。" : "It started to rain, so I put up my umbrella.",
                "extras": [
                    "explain_lang": L10n.lang,
                    "usage_chunks": [
                        ["parts": [["text": "傘", "pos": "N"], ["text": "を", "pos": "P"], ["text": "さす", "pos": "V"]], "ja": zh ? "撐傘" : "put up an umbrella"],
                        ["parts": [["text": "傘", "pos": "N"], ["text": "を", "pos": "P"], ["text": "たたむ", "pos": "V"]], "ja": zh ? "把傘收起來" : "fold an umbrella"],
                    ],
                    "kanji_breakdown": [["kanji": "傘", "meaning": zh ? "傘" : "umbrella", "on": "サン", "kun": "かさ"]],
                    "counters": [["word": "一本", "reading": "いっぽん",
                                  "note": zh ? "細長的東西用「本」來數，傘也是。" : "Long, thin things — umbrellas too — are counted with 本."]],
                    "related_words": [["word": "日傘", "kind": "rel", "reading": "ひがさ", "note": zh ? "遮陽用的傘" : "a parasol for the sun"]],
                ] as [String: Any],
            ]
        case .en:
            obj = [
                "id": "w-umbrella", "headword": "umbrella", "language": "en",
                "meaning_ja": zh ? "雨傘" : "傘", "part_of_speech": "noun",
                "example_sentence": "Don't forget your umbrella — it's going to rain.",
                "example_translation": zh ? "別忘了帶傘，快要下雨了。" : "傘を忘れないで。雨が降りそうだよ。",
                "extras": [
                    "explain_lang": L10n.lang,
                    "usage_chunks": [
                        ["parts": [["text": "open", "pos": "V"], ["text": "an umbrella", "pos": "N"]], "ja": zh ? "打開傘" : "傘を開く"],
                        ["parts": [["text": "share", "pos": "V"], ["text": "an umbrella", "pos": "N"]], "ja": zh ? "一起撐一把傘" : "相合い傘をする"],
                    ],
                    "forms": ["plural": "umbrellas"],
                    "countability": ["kind": "countable", "article": "an",
                                     "note": zh ? "可數名詞，前面用 an（母音開頭）。" : "数えられる名詞。母音で始まるので an を付ける。"],
                    "stress": ["syllables": ["um", "brel", "la"], "primary": 1],
                ] as [String: Any],
            ]
        }
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "lang-\(kind)", wordId: kind == .ja ? "w-kasa" : "w-umbrella", objectImageUrl: nil, cutoutImageUrl: nil,
                       selfieImageUrl: nil, caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var body: some View {
        WordDetailView(sticker: sticker, previewFocus: .usageChunks)
    }
}
/// The review 4-choice card and its answer panel, for a Mandarin, Japanese or English word — to check
/// the quiz prompt, the choices (learning language only) and the notes (display language only).
private struct ReviewPreview: View {
    let learning: String
    let answered: Bool
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var size: CGSize = .zero

    private var card: ReviewCard {
        ImageCache.shared.set(PreviewFixtures.photo, for: "preview/review.jpg")
        let zh = L10n.lang == "zh-TW", en = L10n.lang == "en"
        let w: [String: Any]
        switch learning {
        case "ja":
            w = ["id": "rq", "headword": "傘", "reading_zhuyin": "かさ", "language": "ja",
                 "meaning_ja": zh ? "雨傘" : "umbrella", "example_sentence": "傘をさしました。",
                 "example_translation": zh ? "撐了傘。" : "I put up my umbrella."]
        case "en":
            w = ["id": "rq", "headword": "mango", "language": "en", "meaning_ja": zh ? "芒果" : "マンゴー",
                 "example_sentence": "This mango is really sweet.", "example_translation": zh ? "這顆芒果很甜。" : "このマンゴーはとても甘い。",
                 "extras": ["explain_lang": L10n.lang,
                            "usage_chunks": [["parts": [["text": "a ripe", "pos": "A"], ["text": "mango", "pos": "N"]], "ja": zh ? "熟透的芒果" : "熟したマンゴー"]]] as [String: Any]]
        default:
            w = ["id": "rq", "headword": "芒果", "reading_zhuyin": "ㄇㄤˊ ㄍㄨㄛˇ", "language": "zh-TW",
                 "meaning_ja": en ? "mango" : "マンゴー", "example_sentence": "這顆芒果很甜。",
                 "example_translation": en ? "This mango is very sweet." : "このマンゴーはとても甘い。",
                 "extras": ["explain_lang": L10n.lang,
                            "usage_chunks": [["parts": [["text": "芒果", "pos": "N"], ["text": "很", "pos": "ADV"], ["text": "甜", "pos": "VS"]], "ja": en ? "Mangoes are very sweet" : "マンゴーはとても甘い"],
                                             ["parts": [["text": "切", "pos": "V"], ["text": "芒果", "pos": "N"]], "ja": en ? "cut a mango" : "マンゴーを切る"]],
                            "measure_words": [["word": "顆", "zhuyin": "ㄎㄜ", "note": en ? "for round fruit" : "丸い果物に"]]] as [String: Any]]
        }
        let data = (try? JSONSerialization.data(withJSONObject: w)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        let s = Sticker(id: "review", wordId: "rq", objectImageUrl: "preview/review.jpg", cutoutImageUrl: nil, selfieImageUrl: nil,
                        caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
        return ReviewCard(review: ReviewState(id: "r1", stickerId: "review", ease: 2.5, intervalDays: 1), sticker: s)
    }

    var body: some View {
        // The learning language first, so the choices and readings are drawn for it (DEBUG preview only).
        let _ = { NativeAPI.targetLanguage = learning }()
        let c = card
        let choices = [QuizChoice(headword: c.sticker.word?.headword ?? "", zhuyin: c.sticker.word?.readingZhuyin)]
            + ReviewStore.fallback(for: learning, categoryKey: c.sticker.categoryKey).filter { $0.headword != c.sticker.word?.headword }.prefix(3)
        ZStack(alignment: .bottom) {
            AppBackground()
            ScrollView {
                // The review's own margins (ReviewView), so the card stands as it does in the app.
                QuizCard(card: c, choices: choices, percent: 62, isAnswered: answered, sideBySide: spread,
                         onAnswer: { _, _ in }, onBadge: {})
                    .padding(.horizontal, 16)
                    .padding(.top, 40)
                    .uiReady("preview")
            }
            if answered {
                AnswerPanel(sticker: c.sticker, correct: true, onDex: {}, onNext: {})
                    .answerSheetColumn(wide: spread, width: size.width)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }

    private var spread: Bool { QuizCard.isSpread(widthClass: widthClass, width: size.width, height: size.height) }
}

/// The word page of a catch made in selfie mode (冰火菠蘿油 held up in the selfie), opened on the selfie side: its
/// cut-out (the person and the bun) with 「元の写真」 (`-uiPreview selfie`), or the selfie as it was taken, whole and at
/// its own shape (`-uiPreview selfie-original`). Vision does not run on the simulator, so the cut-out is drawn here.
private struct SelfieDetailPreview: View {
    let original: Bool

    private static let selfieSize = CGSize(width: 900, height: 1200)

    /// The person and the bun they hold (the selfie's foreground).
    private static func drawPersonWithBun(_ c: CGContext) {
        UIColor(red: 0.2, green: 0.36, blue: 0.62, alpha: 1).setFill()   // shirt
        c.addPath(UIBezierPath(roundedRect: CGRect(x: 200, y: 700, width: 500, height: 520), cornerRadius: 160).cgPath)
        c.fillPath()
        UIColor(red: 0.96, green: 0.8, blue: 0.68, alpha: 1).setFill()   // face and hands
        c.fillEllipse(in: CGRect(x: 320, y: 300, width: 260, height: 320))
        c.fillEllipse(in: CGRect(x: 250, y: 720, width: 110, height: 90))
        c.fillEllipse(in: CGRect(x: 540, y: 720, width: 110, height: 90))
        UIColor(red: 0.2, green: 0.14, blue: 0.1, alpha: 1).setFill()    // hair
        c.addPath(UIBezierPath(roundedRect: CGRect(x: 310, y: 270, width: 280, height: 130), cornerRadius: 60).cgPath)
        c.fillPath()
        drawBun(c, in: CGRect(x: 300, y: 640, width: 300, height: 190))
    }

    private static func drawBun(_ c: CGContext, in r: CGRect) {
        UIColor(red: 0.93, green: 0.66, blue: 0.22, alpha: 1).setFill()
        c.fillEllipse(in: r)
        UIColor(red: 0.98, green: 0.82, blue: 0.42, alpha: 1).setFill()
        c.fillEllipse(in: r.insetBy(dx: r.width * 0.12, dy: r.height * 0.16))
        UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1).setFill()      // the cold butter
        c.fill(CGRect(x: r.midX - r.width * 0.22, y: r.midY - r.height * 0.08, width: r.width * 0.44, height: r.height * 0.16))
    }

    private static let sticker: Sticker = {
        let clear = UIGraphicsImageRendererFormat.default()
        clear.opaque = false
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 900)).image { ctx in
            UIColor(red: 0.95, green: 0.9, blue: 0.82, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 900))
            drawBun(ctx.cgContext, in: CGRect(x: 180, y: 260, width: 540, height: 360))
        }
        let cut = UIGraphicsImageRenderer(size: CGSize(width: 560, height: 380), format: clear).image { ctx in
            drawBun(ctx.cgContext, in: CGRect(x: 10, y: 10, width: 540, height: 360))
        }
        let selfie = UIGraphicsImageRenderer(size: selfieSize).image { ctx in
            let colors = [UIColor(red: 0.82, green: 0.9, blue: 0.86, alpha: 1).cgColor,
                          UIColor(red: 0.62, green: 0.74, blue: 0.7, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: selfieSize.height), options: [])
            }
            UIColor(white: 1, alpha: 0.5).setFill()   // a shop sign behind
            ctx.fill(CGRect(x: 60, y: 90, width: 300, height: 120))
            drawPersonWithBun(ctx.cgContext)
        }
        let selfieCut = UIGraphicsImageRenderer(size: CGSize(width: 500, height: 950), format: clear).image { ctx in
            ctx.cgContext.translateBy(x: -200, y: -270)
            drawPersonWithBun(ctx.cgContext)
        }
        ImageCache.shared.set(photo, for: "preview/bun-photo.jpg")
        ImageCache.shared.set(cut, for: "preview/bun-cutout.png")
        ImageCache.shared.set(selfie, for: "preview/bun-selfie.jpg")
        SelfieCutouts.shared.seedForPreview("preview/bun-selfie.jpg", cutout: selfieCut)
        let json = #"{"id":"w-bun","headword":"冰火菠蘿油","language":"zh-TW","reading_zhuyin":"ㄅㄧㄥ ㄏㄨㄛˇ ㄅㄛ ㄌㄨㄛˊ ㄧㄡˊ","meaning_ja":"冷たいバター入りのパイナップルパン"}"#
        let word = try? JSONDecoder().decode(Word.self, from: Data(json.utf8))
        var s = Sticker(id: "selfie-preview", wordId: "w-bun", objectImageUrl: "preview/bun-photo.jpg",
                        cutoutImageUrl: "preview/bun-cutout.png", selfieImageUrl: "preview/bun-selfie.jpg",
                        caption: nil, locationName: "香港", takenAt: Date(), captureType: "photo", word: word)  // l10n-ignore (place name)
        s.heroRole = "selfie"
        return s
    }()

    var body: some View {
        WordDetailView(sticker: Self.sticker, previewSelfieOriginal: original)
    }
}

/// A word met three times (`-uiPreview slides`): the first catch's cut-out, a re-encounter's cut-out and a
/// re-encounter's photo with no cut-out slide by every 3 seconds, the last followed by the first.
private struct SlidesPreview: View {
    @Environment(DexStore.self) private var dex

    private static func mango(_ hue: CGFloat, size: CGSize, background: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = background
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let c = ctx.cgContext
            if background {
                UIColor(hue: 0.55, saturation: 0.25, brightness: 0.95, alpha: 1).setFill()
                c.fill(CGRect(origin: .zero, size: size))
            }
            UIColor(hue: hue, saturation: 0.85, brightness: 0.98, alpha: 1).setFill()
            c.fillEllipse(in: CGRect(x: size.width * 0.12, y: size.height * 0.2, width: size.width * 0.76, height: size.height * 0.62))
            UIColor(red: 0.2, green: 0.55, blue: 0.25, alpha: 1).setFill()
            c.fillEllipse(in: CGRect(x: size.width * 0.42, y: size.height * 0.08, width: size.width * 0.2, height: size.height * 0.16))
        }
    }

    private static let sticker: Sticker = {
        ImageCache.shared.set(mango(0.11, size: CGSize(width: 520, height: 460), background: false), for: "preview/slide-0.png")
        ImageCache.shared.set(mango(0.08, size: CGSize(width: 900, height: 900), background: true), for: "preview/slide-1.jpg")
        ImageCache.shared.set(mango(0.08, size: CGSize(width: 600, height: 420), background: false), for: "preview/slide-1.png")
        ImageCache.shared.set(mango(0.14, size: CGSize(width: 900, height: 1100), background: true), for: "preview/slide-2.jpg")
        let json = #"{"id":"w-slides","headword":"芒果","language":"zh-TW","reading_zhuyin":"ㄇㄤˊ ㄍㄨㄛˇ","meaning_ja":"マンゴー"}"#
        let word = try? JSONDecoder().decode(Word.self, from: Data(json.utf8))
        return Sticker(id: "slides", wordId: "w-slides", objectImageUrl: "preview/slide-1.jpg", cutoutImageUrl: "preview/slide-0.png",
                       selfieImageUrl: nil, caption: nil, locationName: nil, takenAt: Date().addingTimeInterval(-9 * 86_400),
                       captureType: "photo", word: word)
    }()

    var body: some View {
        WordDetailView(sticker: Self.sticker)
            .onAppear {
                dex.seedEncountersForPreview([
                    .init(id: "e1", stickerId: "slides", image: "preview/slide-1.jpg", cutout: "preview/slide-1.png",
                          place: "台北", at: Date().addingTimeInterval(-4 * 86_400)),  // l10n-ignore (place name)
                    .init(id: "e2", stickerId: "slides", image: "preview/slide-2.jpg", cutout: nil,
                          place: "台南", at: Date().addingTimeInterval(-86_400)),  // l10n-ignore (place name)
                ])
            }
    }
}

/// The cost card of the AI settings on its own (the whole screen is taller than one screenshot).
private struct AdminAiCostsPreview: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                if let costs = AdminAiSettingsPreview.costs {
                    AdminAiCostCard(preview: costs)
                        .padding(16)
                } else {
                    Text("AdminAiCosts mock did not decode")
                }
            }
            .background(AppBackground())
        }
    }
}

/// 「AI を選ぶ」 for every use (the sheet of the AI settings), with the same made-up settings.
private struct AdminAiPickerPreview: View {
    var body: some View {
        if let settings = AdminAiSettingsPreview.settings {
            AdminAiModelPicker(settings: settings, target: .all, previewOnly: true) {}
        } else {
            Text("AdminAiSettings mock did not decode")
        }
    }
}

/// The speed and accuracy card of the AI settings on its own (the whole screen is taller than one screenshot).
private struct AdminAiStatsPreview: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                if let settings = AdminAiSettingsPreview.settings {
                    AdminAiStatsCard(settings: settings, preview: AdminAiSettingsPreview.stats)
                        .padding(16)
                } else {
                    Text("AdminAiSettings mock did not decode")
                }
            }
            .background(AppBackground())
        }
    }
}

/// 設定 → 開発者 →「AI の設定（開発者）」 with made-up settings (no server, no admin check):
/// scan on auto, diary correction moved to OpenRouter, one feature whose provider lost its key.
private struct AdminAiSettingsPreview: View {
    private static let json = """
    {
      "isAdmin": true,
      "status": { "ok": true, "provider": "google", "error": null },
      "main": { "value": "google:gemini-4-hydrogen", "provider": "google", "model": "gemini-4-hydrogen",
                "name": "Gemini 4 Hydrogen", "price": { "inUsd": 1.5, "outUsd": 7.5, "custom": true }, "derived": false },
      "backup": "auto",
      "backupAuto": { "provider": "anthropic", "model": "claude-sonnet-5-5", "resolved": "claude-sonnet-5-5" },
      "recent": { "ok": 12, "failed": 0, "avgMs": 4100 },
      "cost30": { "usd": 7.95, "jpy": 1240, "unpricedCalls": 0, "usdJpy": 156 },
      "undoAvailable": true,
      "catalog": [
        { "id": "google", "name": "Google Gemini", "hasKey": true, "error": null, "models": [
          { "id": "gemini-4-hydrogen", "name": "Gemini 4 Hydrogen", "vision": true, "price": { "inUsd": 1.5, "outUsd": 7.5, "custom": true },
            "inUse": true, "isNew": true, "folded": false },
          { "id": "gemini-4-carbon", "name": "Gemini 4 Carbon", "vision": true, "price": null, "inUse": false, "isNew": true, "folded": false },
          { "id": "gemini-4-argon", "name": "Gemini 4 Argon", "vision": true, "price": null, "inUse": false, "isNew": false, "folded": false },
          { "id": "gemini-3.8-flash", "name": "Gemini 3.8 Flash", "vision": true, "price": { "inUsd": 0.75, "outUsd": 3.75, "custom": false },
            "inUse": false, "isNew": false, "folded": false },
          { "id": "gemini-3.5-flash-lite", "name": "Gemini 3.5 Flash-Lite", "vision": true, "price": { "inUsd": 0.3, "outUsd": 2.5, "custom": false },
            "inUse": false, "isNew": false, "folded": false },
          { "id": "gemini-3.1-pro-preview", "name": "Gemini 3.1 Pro Preview", "vision": true, "price": null, "inUse": false, "isNew": false, "folded": true }
        ] },
        { "id": "openai", "name": "OpenAI (ChatGPT)", "hasKey": false, "error": null, "models": [] },
        { "id": "openrouter", "name": "OpenRouter", "hasKey": true, "error": null, "models": [
          { "id": "anthropic/claude-sonnet-4.5", "name": "anthropic/claude-sonnet-4.5", "vision": true, "price": null, "inUse": true, "isNew": false, "folded": false }
        ] }
      ],
      "features": [
        { "id": "scan", "tier": "flash-lite", "needsVision": true, "labelKey": "aiSet.feature.scan",
          "label": { "ja": "スキャン", "en": "Scan", "zh-TW": "掃描" },
          "description": { "ja": "写真の物・文字の検出、単語の候補、単語帳の読み取り（写真を読めるモデルだけ）。",
                           "en": "Finds objects and text in photos, suggests words and reads wordbook pages (image-capable models only).",
                           "zh-TW": "偵測照片中的物品與文字、提出單字候選、讀取單字本（僅限能讀圖片的模型）。" },
          "value": "auto", "provider": "google", "model": "latest-flash-lite", "resolved": "gemini-3.8-flash-lite", "error": null },
        { "id": "card", "tier": "flash", "needsVision": false, "labelKey": "aiSet.feature.card",
          "label": { "ja": "単語カード", "en": "Word cards", "zh-TW": "單字卡" },
          "description": { "ja": "単語・フレーズのカード生成と作り直し。", "en": "Writes and rewrites word and phrase cards.", "zh-TW": "產生與重寫單字、片語卡。" },
          "value": "auto", "provider": "google", "model": "latest-flash", "resolved": "gemini-3.8-flash", "error": null },
        { "id": "journal", "tier": "flash", "needsVision": false, "labelKey": "aiSet.feature.journal",
          "label": { "ja": "日記の添削", "en": "Diary correction", "zh-TW": "日記批改" },
          "description": { "ja": "日記の添削・書き出しの質問。", "en": "Diary corrections and writing prompts.", "zh-TW": "日記批改與開頭提問。" },
          "value": "openrouter:anthropic/claude-sonnet-4.5", "provider": "openrouter", "model": "anthropic/claude-sonnet-4.5",
          "resolved": "anthropic/claude-sonnet-4.5", "error": null },
        { "id": "audit", "tier": "flash", "needsVision": false, "labelKey": "aiSet.feature.audit",
          "label": { "ja": "自己点検", "en": "Self-check", "zh-TW": "自我檢查" },
          "description": { "ja": "報告された項目の特定・作り直しの判定。", "en": "Finds reported items and decides what to rewrite.", "zh-TW": "找出回報的項目並判斷是否重寫。" },
          "value": "openai:gpt-5-mini", "provider": "google", "model": "latest-flash", "resolved": "gemini-3.8-flash",
          "error": "openai の鍵が無いため既定の AI で動いています" },
        { "id": "future_feature", "tier": "something-new", "needsVision": false,
          "label": { "ja": "新しい機能" }, "value": "auto", "provider": null, "model": null, "resolved": null, "error": null }
      ],
      "tasks": [
        { "id": "photo_candidates", "feature": "scan", "group": "photo", "sameAsMain": true, "needsVision": true, "ios": true,
          "label": { "ja": "写真の単語の候補", "en": "Words from a photo", "zh-TW": "照片的單字候選" },
          "description": { "ja": "撮った写真から単語の候補を出す（写真を読む）", "en": "Suggests words for the photo just taken (reads the photo)", "zh-TW": "從剛拍的照片提出單字候選（讀取照片）" },
          "value": "auto", "backup": "auto", "provider": "google", "model": "latest-flash-lite", "resolved": "gemini-3.8-flash-lite",
          "backupProvider": "lovable", "backupModel": "google/gemini-2.5-flash", "backupResolved": "google/gemini-2.5-flash", "error": null },
        { "id": "card", "feature": "card", "group": "card", "sameAsMain": false, "needsVision": false, "ios": true,
          "label": { "ja": "単語カード", "en": "Word card", "zh-TW": "單字卡" },
          "description": { "ja": "解説・例文・分類など、カードの中身を作る", "en": "Writes the card: explanation, examples, category", "zh-TW": "產生單字卡的內容：解說、例句、分類" },
          "value": "openrouter:anthropic/claude-sonnet-4.5", "backup": "auto", "provider": "openrouter", "model": "anthropic/claude-sonnet-4.5",
          "resolved": "anthropic/claude-sonnet-4.5", "backupProvider": "lovable", "backupModel": "google/gemini-2.5-flash",
          "backupResolved": "google/gemini-2.5-flash", "error": null },
        { "id": "section_regen", "feature": "card", "group": "card", "sameAsMain": true, "needsVision": false, "ios": true,
          "label": { "ja": "項目の作り直し", "en": "Section rewrite", "zh-TW": "重新產生項目" },
          "description": { "ja": "単語ページの項目の作り直し・空欄の補完・報告での直しの案", "en": "Rewrites a section of the word page, fills blanks, drafts fixes for reports", "zh-TW": "重新產生單字頁的項目、補上空白、回報時的修正案" },
          "value": "auto", "backup": "off", "provider": "google", "model": "latest-flash", "resolved": "gemini-3.8-flash",
          "backupProvider": null, "backupModel": null, "backupResolved": null, "error": null },
        { "id": "report_locate", "feature": "audit", "group": "report", "sameAsMain": true, "needsVision": false, "ios": true,
          "label": { "ja": "報告: 間違った項目を探す", "en": "Report: find the wrong part", "zh-TW": "回報：找出錯誤的項目" },
          "description": { "ja": "項目を選ばずに報告された時、どの項目が違うかを探す", "en": "Finds which section is wrong when a report names none", "zh-TW": "回報沒選項目時，找出哪個項目有錯" },
          "value": "openai:gpt-5-mini", "backup": "auto", "provider": "google", "model": "latest-flash", "resolved": "gemini-3.8-flash",
          "backupProvider": "lovable", "backupModel": "google/gemini-2.5-flash", "backupResolved": "google/gemini-2.5-flash",
          "error": "openai の鍵が無いため機能の設定・既定の AI で動いています" },
        { "id": "journal_correct", "feature": "journal", "needsVision": false, "ios": false,
          "label": { "ja": "日記の添削" }, "value": "auto", "backup": "auto", "provider": "google", "model": "latest-flash",
          "resolved": "gemini-3.8-flash", "error": null }
      ],
      "providers": [
        { "id": "google", "name": "Google Gemini", "hasKey": true,
          "models": ["gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.5-flash-lite"],
          "visionModels": ["gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.5-flash-lite"], "error": null },
        { "id": "openai", "name": "OpenAI (ChatGPT)", "hasKey": false, "models": [], "visionModels": [], "error": null },
        { "id": "openrouter", "name": "OpenRouter", "hasKey": true,
          "models": ["anthropic/claude-sonnet-4.5", "openai/gpt-5-mini"], "visionModels": ["anthropic/claude-sonnet-4.5"], "error": null },
        { "id": "brand-new", "name": "Brand New AI", "hasKey": true, "models": [], "visionModels": [], "error": "401 invalid key" }
      ],
      "image": {
        "provider": "google", "model": "gemini-2.5-flash-image", "saved": { "provider": "google", "model": "gemini-2.5-flash-image" },
        "providers": [
          { "id": "lovable", "name": "Lovable AI", "hasKey": true, "defaultModel": "openai/gpt-image-1-mini" },
          { "id": "google", "name": "Google AI Studio", "hasKey": true, "defaultModel": "gemini-2.5-flash-image" },
          { "id": "higgsfield", "name": "Higgsfield", "hasKey": false, "defaultModel": "bytedance/seedream/v4/text-to-image" },
          { "id": "off", "name": "Off", "hasKey": true, "defaultModel": "" }
        ]
      },
      "tts": {
        "defaultEngine": "OpenAI-compatible TTS",
        "languages": {
          "zh-TW": { "provider": "azure", "voice": "zh-TW-HsiaoChenNeural", "model": null, "gender": "female", "incomplete": false },
          "en": { "provider": "default", "voice": "", "model": null, "gender": null, "incomplete": false },
          "ja": { "provider": "elevenlabs", "voice": "", "model": "eleven_flash_v2_5", "gender": null, "incomplete": true }
        },
        "providers": [
          { "id": "azure", "name": "Azure AI Speech", "hasKey": true, "keyEnvs": ["AZURE_SPEECH_KEY"], "models": [],
            "voices": { "zh-TW": ["zh-TW-HsiaoChenNeural", "zh-TW-HsiaoYuNeural", "zh-TW-YunJheNeural"],
                        "en": ["en-US-AvaMultilingualNeural", "en-US-JennyNeural"], "ja": ["ja-JP-NanamiNeural", "ja-JP-KeitaNeural"] } },
          { "id": "gemini", "name": "Gemini TTS", "hasKey": true, "keyEnvs": ["GEMINI_API_KEY"],
            "models": ["gemini-3.8-flash-lite-tts", "gemini-3.8-flash-tts"], "voices": { "zh-TW": [], "en": [], "ja": [] } },
          { "id": "elevenlabs", "name": "ElevenLabs", "hasKey": true, "keyEnvs": ["ELEVENLABS_API_KEY"],
            "models": ["eleven_flash_v2_5", "eleven_v3"], "voices": { "zh-TW": [], "en": [], "ja": [] } }
        ]
      }
    }
    """

    static let settings: AdminAiSettings? = try? JSONDecoder().decode(AdminAiSettings.self, from: Data(json.utf8))

    /// The speed and accuracy numbers (web `adminGetAiStats`): the scan compares Flash-Lite with Claude Haiku.
    static let statsJSON = """
    {
      "isAdmin": true, "truncated": false, "days": 7, "mine": false,
      "tasks": [
        { "task": "photo_candidates", "feature": "scan", "models": [
          { "model": "google:gemini-3.8-flash-lite", "calls": 9, "ok": 8, "failed": 0, "timeouts": 1, "cancelled": 2,
            "okPct": 88.9, "p50": 2200, "p90": 3400, "avgIn": 1850, "avgOut": 320, "costUsd": null,
            "unusable": { "n": 1, "of": 8, "pct": 12.5 },
            "picks": { "n": 7, "top1": 4, "top3": 6, "nativeSearch": 1, "top1Pct": 57.1, "top3Pct": 85.7 } },
          { "model": "anthropic:claude-haiku-5-5", "calls": 4, "ok": 4, "failed": 0, "timeouts": 0, "cancelled": 0,
            "okPct": 100, "p50": 1600, "p90": 2600, "avgIn": 1850, "avgOut": 320, "costUsd": 0.000345,
            "unusable": { "n": 0, "of": 3, "pct": 0 },
            "picks": { "n": 3, "top1": 2, "top3": 3, "nativeSearch": 0, "top1Pct": 66.7, "top3Pct": 100 } }
        ] },
        { "task": "card", "feature": "card", "models": [
          { "model": "google:gemini-3.8-flash", "calls": 4, "ok": 4, "failed": 0, "timeouts": 0, "cancelled": 0,
            "okPct": 100, "p50": 15800, "p90": 21000, "avgIn": 10200, "avgOut": 2050, "costUsd": 0.0153,
            "unusable": null, "picks": null }
        ] }
      ],
      "tests": [
        { "task": "photo_candidates", "model": "google:gemini-3.8-flash-lite", "lang": "zh-TW", "n": 33, "ok": 33,
          "failed": 0, "top1": 23, "top3": 30, "top1Pct": 69.7, "top3Pct": 90.9, "p50": 2100, "p90": 2900, "costUsd": null },
        { "task": "photo_candidates", "model": "anthropic:claude-haiku-5-5", "variant": "thinking-off", "lang": "zh-TW",
          "n": 33, "ok": 32, "failed": 1, "top1": 21, "top3": 28, "top1Pct": 63.6, "top3Pct": 84.8, "p50": 1600,
          "p90": 2300, "costUsd": 0.0003 }
      ]
    }
    """

    static let stats: AdminAiStats? = try? JSONDecoder().decode(AdminAiStats.self, from: Data(statsJSON.utf8))

    /// What the AI cost (web `adminGetAiCosts`): cards on Gemini and on the Lovable gateway (no price entered yet).
    static let costsJSON = """
    {
      "isAdmin": true, "truncated": false, "days": 30, "since": "2026-09-14T12:00:00.000Z", "usdJpy": 156,
      "total": { "calls": 104, "ok": 79, "failed": 25, "tokensIn": 393800, "tokensOut": 87700, "usd": 0.0918, "unpricedCalls": 35 },
      "tasks": [
        { "task": "card", "feature": "card", "ios": true, "label": { "ja": "単語カード", "en": "Word card", "zh-TW": "單字卡" },
          "calls": 58, "ok": 33, "failed": 25, "tokensIn": 333698, "tokensOut": 78245, "usd": 0.0411, "unpricedCalls": 25,
          "models": [ { "model": "google:gemini-3.8-flash", "calls": 19, "usd": 0.0411 },
                      { "model": "lovable:google/gemini-2.5-flash", "calls": 25, "usd": null } ] },
        { "task": "photo_candidates", "feature": "scan", "ios": true, "label": { "ja": "写真の単語の候補", "en": "Words from a photo", "zh-TW": "照片的單字候選" },
          "calls": 26, "ok": 15, "failed": 11, "tokensIn": 60074, "tokensOut": 8830, "usd": 0.0100, "unpricedCalls": 10,
          "models": [ { "model": "google:gemini-3.5-flash-lite", "calls": 15, "usd": 0.0100 },
                      { "model": "lovable:google/gemini-2.5-flash", "calls": 11, "usd": null } ] },
        { "task": "category_backfill", "feature": "lexicon", "ios": false, "label": { "ja": "棚の分類の付け直し", "en": "Category backfill", "zh-TW": "分類的重新整理" },
          "calls": 4, "ok": 0, "failed": 4, "tokensIn": 0, "tokensOut": 0, "usd": 0, "unpricedCalls": 0,
          "models": [ { "model": "google:gemini-3.8-flash", "calls": 4, "usd": 0 } ] }
      ],
      "models": [
        { "model": "google:gemini-3.8-flash", "calls": 23, "ok": 3, "failed": 20, "tokensIn": 30487, "tokensOut": 4850, "usd": 0.0411, "unpricedCalls": 0,
          "price": { "inUsd": 0.75, "outUsd": 3.75, "source": "ai.google.dev/gemini-api/docs/pricing (checked 2026-10-11)", "custom": false } },
        { "model": "google:gemini-3.5-flash-lite", "calls": 15, "ok": 5, "failed": 10, "tokensIn": 19275, "tokensOut": 1697, "usd": 0.0100, "unpricedCalls": 0,
          "price": { "inUsd": 0.3, "outUsd": 2.5, "source": "ai.google.dev/gemini-api/docs/pricing (checked 2026-10-11)", "custom": false } },
        { "model": "lovable:google/gemini-2.5-flash", "calls": 36, "ok": 35, "failed": 1, "tokensIn": 293196, "tokensOut": 70487, "usd": 0, "unpricedCalls": 35,
          "price": null }
      ],
      "daily": [
        { "day": "2026-10-08", "calls": 0, "usd": 0 }, { "day": "2026-10-09", "calls": 6, "usd": 0.006 },
        { "day": "2026-10-10", "calls": 14, "usd": 0.021 }, { "day": "2026-10-11", "calls": 31, "usd": 0.034 },
        { "day": "2026-10-12", "calls": 12, "usd": 0.004 }, { "day": "2026-10-13", "calls": 18, "usd": 0.011 },
        { "day": "2026-10-14", "calls": 23, "usd": 0.0158 }
      ],
      "customPrices": []
    }
    """

    static let costs: AdminAiCosts? = try? JSONDecoder().decode(AdminAiCosts.self, from: Data(costsJSON.utf8))

    var body: some View {
        NavigationStack {
            if let settings = Self.settings {
                AdminAiSettingsView(preview: settings, previewStats: Self.stats, previewCosts: Self.costs)
            } else {
                Text("AdminAiSettings mock did not decode")
            }
        }
    }
}

/// The word page while its sections are written (`-uiPreview waitword`, owner 2026-11-24): 意味 is in, 使い方 and 例文 are
/// still being written (`SectionSkeleton`) and 台湾メモ is written again with ↻ — the blue-white light runs round each of the
/// three (`waitBeam`), not round 意味.
private struct WaitWordPreview: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SectionCard(title: CardSection.meaning.title, icon: CardSection.meaning.icon) {
                    Text(L10n.lang == "en" ? "teppan noodles" : L10n.lang == "zh-TW" ? "鐵板上淋醬的麵" : "鉄板焼きそば")
                        .scaledFont(size: 20, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                }
                SectionSkeleton(title: CardSection.usageChunks.title, icon: CardSection.usageChunks.icon)
                SectionSkeleton(title: CardSection.example.title, icon: CardSection.example.icon)
                SectionCard(title: CardSection.taiwanNote.title, icon: CardSection.taiwanNote.icon) {
                    SentenceRows(text: L10n.lang == "en"
                                 ? "Teppan noodles are a breakfast-shop classic. The sauce sizzles on the hot plate."
                                 : L10n.lang == "zh-TW" ? "鐵板麵是早餐店的經典。醬汁淋在熱鐵板上滋滋作響。"
                                 : "鐵板麵は朝食店の定番です。熱い鉄板の上でソースがジュッと音を立てます。", ruled: false)
                }
                .environment(\.sectionRefresh, SectionRefresh(running: true) {})
            }
            .padding(16)
            .uiReady("preview")
        }
        .background(Theme.background)
    }
}

/// 「作り直す」 on 台湾メモ (`-uiPreview regen`, `RegenDust`): every 4.5 s the button is pressed; the old text breaks
/// into dust from left to right, the cloud swirls while the "server" writes (1.6 s), then the new text gathers back.
/// CI records it as a video (ios-check.yml).
private struct RegenPreview: View {
    @State private var running = false
    @State private var second = false

    private var text: String {
        let zh = L10n.lang == "zh-TW", en = L10n.lang == "en"
        if second {
            return zh ? "夏天的台灣到處都買得到冰淇淋。便利商店的冰品也很多。" : en ? "In summer, ice cream is sold everywhere in Taiwan. Convenience stores have many frozen treats too." : "台湾の夏は、どこでもアイスが買えます。コンビニのアイスも種類が豊富です。"
        }
        return zh ? "台灣的冰淇淋口味很多，芋頭和花生最受歡迎。夜市也常常看到。" : en ? "Ice cream in Taiwan comes in many flavours; taro and peanut are favourites. You often see it at night markets." : "台湾のアイスは味が豊富で、タロイモやピーナッツが人気です。夜市でもよく見かけます。"
    }

    var body: some View {
        ScrollView {
            SectionCard(title: L("台湾メモ"), icon: "mappin") {
                SentenceRows(text: text, ruled: false)
            }
            .environment(\.sectionRefresh, SectionRefresh(running: running) {})
            .padding(16)
            .uiReady("preview")
        }
        .background(Theme.background)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.2))
                running = true
                try? await Task.sleep(for: .seconds(1.6))
                second.toggle()
                running = false
                try? await Task.sleep(for: .seconds(1.7))
            }
        }
    }
}
#endif

/// The end of a review round: score ring, missed words to try again, and "review more".
private struct DonePreview: View {
    var body: some View {
        ZStack {
            AppBackground()
            ReviewDone(total: 12, correct: 9, doneToday: 12, missed: 3, isRetry: false, canLoadMore: true) {}
                .padding(16)
        }
    }
}

/// Home (the album) as a guest sees it: the empty album, read once so the skeleton ends.
private struct HomePreview: View {
    @Environment(DexStore.self) private var dex
    /// `-uiPreview home-again` (owner 2026-10-16): the newest word met again twice today — the day still shows it once
    /// and counts it once (`AlbumDay.onePerWord`).
    var metAgain = false
    /// `-uiPreview home-sample`: the sample 珍珠奶茶 alone, as a new account's home looks before its first photo.
    var sampleOnly = false

    var body: some View {
        HomeView()
            .environment(\.colorScheme, .light)  // as in MainTabView: the paper album stays paper
            .task {
                guard metAgain || sampleOnly else { return await dex.load() }
                let now = Date()
                let sample = SampleSticker.make(reader: L10n.lang, takenAt: now.addingTimeInterval(-30))
                SampleSticker.seedReadings()
                if sampleOnly {
                    dex.stickers = sample.map { [$0] } ?? []
                } else {
                    // 咖啡 caught yesterday (the welcome screen's own cut-out) and met again twice today, the sample 珍珠奶茶
                    // today: today shows 咖啡 once, 「2語」.
                    let coffee = Self.sticker("again-coffee", "咖啡", zhuyin: "ㄎㄚ ㄈㄟ", pinyin: "kā fēi",
                                              image: WelcomeImage.load("welcome_sticker_coffee"), at: now.addingTimeInterval(-86_400))
                    dex.stickers = [sample, coffee].compactMap { $0 }
                    #if DEBUG
                    dex.seedEncountersForPreview([
                        .init(id: "again-1", stickerId: coffee.id, image: coffee.objectImageUrl, cutout: coffee.cutoutImageUrl,
                              place: nil, at: now.addingTimeInterval(-180)),
                        .init(id: "again-2", stickerId: coffee.id, image: coffee.objectImageUrl, cutout: coffee.cutoutImageUrl,
                              place: nil, at: now.addingTimeInterval(-120)),
                    ])
                    #endif
                }
                dex.hasLoaded = true
                try? await Task.sleep(for: .milliseconds(600))
                UIReady.mark("preview")
            }
    }

    /// A made-up word with a real cut-out (and a photo drawn around it) kept in memory (no network in the preview).
    private static func sticker(_ id: String, _ head: String, zhuyin: String, pinyin: String, image: UIImage?, at: Date) -> Sticker {
        let cutout = image ?? UIGraphicsImageRenderer(size: CGSize(width: 300, height: 270)).image { ctx in
            UIColor(hue: 0.08, saturation: 0.7, brightness: 0.6, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 300, height: 270))
        }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 450)).image { ctx in
            UIColor(hue: 0.58, saturation: 0.12, brightness: 0.96, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 450))
            let fit = min(400 / cutout.size.width, 380 / cutout.size.height)
            let w = cutout.size.width * fit, h = cutout.size.height * fit
            cutout.draw(in: CGRect(x: (600 - w) / 2, y: (450 - h) / 2, width: w, height: h))
        }
        ImageCache.shared.set(photo, for: "preview/\(id).jpg")
        ImageCache.shared.set(cutout, for: "preview/\(id)-cutout.png")
        let json = #"{"id":"w-\#(id)","headword":"\#(head)","reading_zhuyin":"\#(zhuyin)","pinyin":"\#(pinyin)"}"#
        let word = try? JSONDecoder().decode(Word.self, from: Data(json.utf8))
        return Sticker(id: id, wordId: "w-\(id)", objectImageUrl: "preview/\(id).jpg", cutoutImageUrl: "preview/\(id)-cutout.png",
                       selfieImageUrl: nil, caption: nil, locationName: nil, takenAt: at, captureType: "photo", word: word)
    }
}

/// The dex of a new account: the sample 珍珠奶茶 in its square of 飲み物 (`-uiPreview dex-sample`).
private struct SampleDexPreview: View {
    @Environment(DexStore.self) private var dex
    var mode: DexMode = .grid

    var body: some View {
        DexView(start: mode)
            .task {
                SampleSticker.seedReadings()
                dex.stickers = SampleSticker.make(reader: L10n.lang, takenAt: Date().addingTimeInterval(-30)).map { [$0] } ?? []
                dex.hasLoaded = true
                try? await Task.sleep(for: .milliseconds(800))
                UIReady.mark("preview")
            }
    }
}

/// The camera screen when camera access was refused (CaptureView `.denied`).
private struct CameraBlockedPreview: View {
    var body: some View {
        CameraMessageView(icon: "camera.fill", title: L("カメラの使用が許可されていません"),
                          message: L("1. 下の「設定を開く」を押す\n2. 「カメラ」をオンにして、この画面に戻る"),
                          buttonTitle: L("設定を開く")) {}
            .ignoresSafeArea()
            .denseTypeSizeCap()  // as inside CaptureView
    }
}

/// The word page of 馬桶 scrolled to 「使い方パターン」 (`-uiPreview patterns`, owner 2026-10-23): three patterns as the server
/// writes them (`usage_patterns`: scene, formula with readings and one swappable block, example cut into words, note),
/// through the same reader-language filter as real cards.
private struct PatternsPreview: View {
    private let legacy: Bool

    init(pref: String, pos: Bool, legacy: Bool = false) {
        UserDefaults.standard.set(pref, forKey: "reading.pref")
        UserDefaults.standard.set(pos, forKey: "chunk.posColors")
        self.legacy = legacy
    }

    private static func pick(_ ja: String, _ en: String, _ zh: String) -> String {
        L10n.lang == "en" ? en : L10n.lang == "zh-TW" ? zh : ja
    }

    private static func part(_ text: String, _ pos: String, _ pinyin: String, _ zhuyin: String, ja: String = "",
                             alts: [[String: Any]]? = nil) -> [String: Any] {
        var p: [String: Any] = ["text": text, "pos": pos, "pinyin": pinyin, "zhuyin": zhuyin]
        if !ja.isEmpty { p["ja"] = ja }
        if let alts { p["slot"] = true; p["alts"] = alts }
        return p
    }

    private static var sticker: Sticker {
        let matong = part("馬桶", "N", "mǎ tǒng", "ㄇㄚˇ ㄊㄨㄥˇ", ja: pick("トイレ", "the toilet", "馬桶"))
        let patterns: [[String: Any]] = [
            ["kind": "state", "share": 45,
             "scene": pick("トイレが詰まった・流れない時", "When the toilet is clogged or won't flush", "馬桶堵住、沖不下去的時候"),
             "chunk": ["parts": [matong,
                                 part("塞住了", "V", "sāi zhù le", "ㄙㄞ ㄓㄨˋ ˙ㄌㄜ", ja: pick("詰まった", "is clogged", "塞住了"),
                                      alts: [["text": "不通", "ja": pick("流れない", "won't drain", "不通"), "pinyin": "bù tōng", "zhuyin": "ㄅㄨˋ ㄊㄨㄥ"],
                                             ["text": "壞了", "ja": pick("壊れた", "is broken", "壞了"), "pinyin": "huài le", "zhuyin": "ㄏㄨㄞˋ ˙ㄌㄜ"]])],
                       "ja": pick("トイレが詰まった", "the toilet is clogged", "馬桶塞住了")],
             "example": ["zh": "糟糕，馬桶塞住了，水完全沖不下去！",
                         "ja": pick("やばい、トイレが詰まって水が全然流れない！", "Oh no, the toilet's clogged and the water won't go down at all!", ""),
                         "chunk_in_example": true,
                         "chunks": [["text": "糟糕", "pos": "Vs"], ["text": "，", "pos": "Ptc"], ["text": "馬桶", "pos": "N"], ["text": "塞住了", "pos": "V"],
                                    ["text": "，", "pos": "Ptc"], ["text": "水", "pos": "N"], ["text": "完全", "pos": "Adv"], ["text": "沖不下去", "pos": "V"],
                                    ["text": "！", "pos": "Ptc"]]],
             "note": pick("塞住了は詰まって動かない状態。水が流れないだけなら不通、壊れて使えないなら壞了。",
                          "塞住了 is stuck and not moving. If it just won't drain, 不通; if it is broken, 壞了.", "")],
            ["kind": "action", "share": 35, "scene": pick("トイレを使った後", "After using the toilet", "上完廁所之後"),
             "chunk": ["parts": [part("沖", "V", "chōng", "ㄔㄨㄥ", ja: pick("水を流す", "flush", "沖")), matong],
                       "ja": pick("トイレの水を流す", "flush the toilet", "沖馬桶")],
             "example": ["zh": "上完記得沖馬桶喔！", "ja": pick("使ったら流すのを忘れないでね！", "Remember to flush after you go!", ""),
                         "chunk_in_example": true,
                         "chunks": [["text": "上完", "pos": "V"], ["text": "記得", "pos": "V"], ["text": "沖", "pos": "V"], ["text": "馬桶", "pos": "N"], ["text": "喔", "pos": "Ptc"], ["text": "！", "pos": "Ptc"]]],
             "note": ""],
            ["kind": "action", "share": 20, "scene": pick("トイレを掃除する時", "When cleaning the toilet", "刷馬桶的時候"),
             "chunk": ["parts": [part("刷", "V", "shuā", "ㄕㄨㄚ", ja: pick("掃除する", "scrub", "刷")), matong],
                       "ja": pick("トイレを掃除する", "scrub the toilet", "刷馬桶")],
             "example": ["zh": "週末我來刷馬桶，你掃地。",
                         "ja": pick("週末は私がトイレを掃除するから、あなたは床を掃いて。", "This weekend I'll scrub the toilet; you sweep the floor.", ""),
                         "chunk_in_example": true,
                         "chunks": [["text": "週末", "pos": "N"], ["text": "我", "pos": "N"], ["text": "來", "pos": "V"], ["text": "刷", "pos": "V"], ["text": "馬桶", "pos": "N"],
                                    ["text": "，", "pos": "Ptc"], ["text": "你", "pos": "N"], ["text": "掃地", "pos": "V"], ["text": "。", "pos": "Ptc"]]],
             "note": ""],
        ]
        let obj: [String: Any] = [
            "id": "w-matong", "headword": "馬桶", "language": "zh-TW", "reading_zhuyin": "ㄇㄚˇ ㄊㄨㄥˇ", "pinyin": "mǎtǒng",
            "meaning_ja": pick("便器", "toilet (bowl)", "馬桶"), "part_of_speech": "N", "level": "TOCFL-2",
            "example_sentence": "糟糕，馬桶塞住了，水完全沖不下去！",
            "example_translation": pick("やばい、トイレが詰まって水が全然流れない！", "Oh no, the toilet's clogged and the water won't go down at all!", ""),
            "extras": [
                "explain_lang": L10n.lang, "usage_v": 2, "usage_patterns": patterns,
                "usage_chunks": patterns.map { $0["chunk"] as Any },
                "measure_words": [["word": "一個", "zhuyin": "ㄧˊ ˙ㄍㄜ", "pinyin": "yí ge", "note": pick("便器を数える時の量詞。", "The measure word for a toilet.", "")]],
            ],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "patterns", wordId: "w-matong", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    /// 電視遙控器 as the owner's 2026-10-23 evening screenshot had it: two examples and two formulas, no patterns. 找＋電視遙控器
    /// pairs with its sentence; 按＋電視遙控器 has none; the first sentence belongs to no formula.
    private static var legacySticker: Sticker {
        let obj: [String: Any] = [
            "id": "w-remote", "headword": "電視遙控器", "language": "zh-TW", "reading_zhuyin": "ㄉㄧㄢˋ ㄕˋ ㄧㄠˊ ㄎㄨㄥˋ ㄑㄧˋ",
            "pinyin": "diànshì yáokòngqì", "meaning_ja": pick("テレビのリモコン", "TV remote", "電視遙控器"), "part_of_speech": "N", "level": "TOCFL-3",
            "example_sentence": "電視遙控器在哪裡？", "example_translation": pick("テレビのリモコンはどこ？", "Where's the TV remote?", ""),
            "extras": [
                "explain_lang": L10n.lang,
                "example_scene": pick("家の中でリモコンが見当たらないとき", "When the remote is nowhere to be found at home", "在家裡找不到遙控器的時候"),
                "example_scene_for": "電視遙控器在哪裡？",
                "examples_extra": [["zh": "我在找電視遙控器，你有看到嗎？", "ja": pick("テレビのリモコンを探してるんだけど、見なかった？", "I'm looking for the TV remote, have you seen it?", ""),
                                    "scene": pick("リモコンを探しているとき", "When looking for the remote", "在找遙控器的時候"), "scene_for": "我在找電視遙控器，你有看到嗎？",
                                    "chunks": [["text": "我", "pos": "N"], ["text": "在", "pos": "Adv"], ["text": "找", "pos": "V"], ["text": "電視遙控器", "pos": "N"], ["text": "，", "pos": "Ptc"],
                                               ["text": "你", "pos": "N"], ["text": "有", "pos": "V"], ["text": "看到", "pos": "V"], ["text": "嗎", "pos": "Ptc"], ["text": "？", "pos": "Ptc"]]]],
                "usage_chunks": [
                    ["parts": [["text": "找", "pos": "V", "pinyin": "zhǎo", "zhuyin": "ㄓㄠˇ", "ja": pick("探す", "look for", "找")],
                               ["text": "電視遙控器", "pos": "N", "pinyin": "diàn shì yáo kòng qì", "zhuyin": "ㄉㄧㄢˋ ㄕˋ ㄧㄠˊ ㄎㄨㄥˋ ㄑㄧˋ"]],
                     "ja": pick("テレビのリモコンを探す", "look for the TV remote", "找電視遙控器")],
                    ["parts": [["text": "按", "pos": "V", "pinyin": "àn", "zhuyin": "ㄢˋ", "ja": pick("押す", "press", "按")],
                               ["text": "電視遙控器", "pos": "N", "pinyin": "diàn shì yáo kòng qì", "zhuyin": "ㄉㄧㄢˋ ㄕˋ ㄧㄠˊ ㄎㄨㄥˋ ㄑㄧˋ"]],
                     "ja": pick("テレビのリモコンを押す", "press the TV remote", "按電視遙控器")],
                ],
                "measure_words": [["word": "一支", "zhuyin": "ㄧˋ ㄓ", "pinyin": "yì zhī", "note": pick("リモコンを数える時の量詞。", "The measure word for a remote.", "")]],
            ],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "patterns-legacy", wordId: "w-remote", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var body: some View {
        WordDetailView(sticker: legacy ? Self.legacySticker : Self.sticker, previewFocus: .usageChunks)
    }
}

/// Swappable chunk parts with the wheel open (docs/chunk-rules.md C5/C6): 跟＋男朋友＋吵架 and 芒果＋很＋甜.
private struct ChunkWheelPreview: View {
    private var reader: String { L10n.lang }

    private func gloss(_ ja: String, _ en: String, _ zh: String) -> String { reader == "en" ? en : reader == "zh-TW" ? zh : ja }

    private var quarrel: UsageChunk {
        let alts = [("女朋友", "彼女", "girlfriend", "女朋友"), ("朋友", "友達", "a friend", "朋友"), ("同事", "同僚", "a coworker", "同事"),
                    ("爸媽", "両親", "my parents", "爸媽"), ("室友", "ルームメイト", "a roommate", "室友")]  // l10n-ignore (preview data)
        return UsageChunk(parts: [
            ChunkPart(text: "跟", pos: "Prep"),  // l10n-ignore (target word)
            ChunkPart(text: "男朋友", pos: "N", slot: true, ja: gloss("彼氏", "my boyfriend", "男朋友"),  // l10n-ignore (preview data)
                      alts: alts.map { ChunkAlt(text: $0.0, ja: gloss($0.1, $0.2, $0.3)) }),
            ChunkPart(text: "吵架", pos: "V"),  // l10n-ignore (target word)
        ], ja: gloss("彼氏と喧嘩する", "argue with my boyfriend", "跟男朋友吵架"))  // l10n-ignore (preview data)
    }

    private var mango: UsageChunk {
        let raw = [ChunkPart(text: "芒果", pos: "N"), ChunkPart(text: "甜", pos: "Vs")]  // l10n-ignore (target word)
        return UsageChunk(parts: ChunkRules.tidy(raw, headword: "芒果", target: "zh-TW", reader: reader),  // l10n-ignore (target word)
                          ja: gloss("マンゴーはとても甘い", "Mangoes are very sweet", "芒果很甜"))  // l10n-ignore (preview data)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ChunkLineView(chunk: quarrel, headword: "吵架", target: "zh-TW", startOpen: 1)  // l10n-ignore (target word)
                Divider()
                ChunkLineView(chunk: mango, headword: "芒果", target: "zh-TW", startOpen: 1)  // l10n-ignore (target word)
            }
            .padding(20)
            .background(.white, in: .rect(cornerRadius: 24))
            .padding(16)
        }
        .background(Theme.background)
    }
}

/// Chunk blocks with the server's per-token readings (`-uiPreview readings` zhuyin / `readings-pinyin`, 2026-10-15):
/// the first two chunks carry readings on every token, the third is an older card's chunk without any.
private struct ChunkReadingsPreview: View {
    /// The card's inner width (nil: the screen's).
    var width: CGFloat?

    init(pref: String, width: CGFloat? = nil) {
        UserDefaults.standard.set(pref, forKey: "reading.pref")
        self.width = width
    }

    private func gloss(_ ja: String, _ en: String, _ zh: String) -> String { L10n.lang == "en" ? en : L10n.lang == "zh-TW" ? zh : ja }

    private var order: UsageChunk {
        UsageChunk(parts: [ChunkPart(text: "點", pos: "V", pinyin: "diǎn", zhuyin: "ㄉㄧㄢˇ"),
                           ChunkPart(text: "一份", pos: "M", pinyin: "yí fèn", zhuyin: "ㄧˊ ㄈㄣˋ"),
                           ChunkPart(text: "鐵板麵", pos: "N", pinyin: "tiě bǎn miàn", zhuyin: "ㄊㄧㄝˇ ㄅㄢˇ ㄇㄧㄢˋ")],
                   ja: gloss("鉄板焼きそばを一人前注文する", "order one teppan noodles", "點一份鐵板麵"))
    }

    private var quarrel: UsageChunk {
        UsageChunk(parts: [ChunkPart(text: "跟", pos: "Prep", pinyin: "gēn", zhuyin: "ㄍㄣ"),
                           ChunkPart(text: "男朋友", pos: "N", slot: true, ja: gloss("彼氏", "my boyfriend", "男朋友"),
                                     alts: [ChunkAlt(text: "朋友", ja: gloss("友達", "a friend", "朋友"))],
                                     pinyin: "nán péng yǒu", zhuyin: "ㄋㄢˊ ㄆㄥˊ ㄧㄡˇ"),
                           ChunkPart(text: "吵架", pos: "V", pinyin: "chǎo jià", zhuyin: "ㄔㄠˇ ㄐㄧㄚˋ")],
                   ja: gloss("彼氏と喧嘩する", "argue with my boyfriend", "跟男朋友吵架"))
    }

    /// A neutral tone (˙ㄗ) and the degree word the app puts in (C8: 滷味＋很＋入味), drawn like the others.
    private var tasty: UsageChunk {
        UsageChunk(parts: [ChunkPart(text: "鐵板麵", pos: "N", pinyin: "tiě bǎn miàn", zhuyin: "ㄊㄧㄝˇ ㄅㄢˇ ㄇㄧㄢˋ"),
                           ChunkPart(text: "很", pos: "Adv", pinyin: "hěn", zhuyin: "ㄏㄣˇ"),
                           ChunkPart(text: "香", pos: "Vs", pinyin: "xiāng", zhuyin: "ㄒㄧㄤ")],
                   ja: gloss("鉄板焼きそばがいい香り", "the teppan noodles smell great", "鐵板麵很香"))
    }

    private var brush: UsageChunk {
        UsageChunk(parts: [ChunkPart(text: "用", pos: "V", pinyin: "yòng", zhuyin: "ㄩㄥˋ"),
                           ChunkPart(text: "刷子", pos: "N", pinyin: "shuā zi", zhuyin: "ㄕㄨㄚ ˙ㄗ"),
                           ChunkPart(text: "刷鐵板", pos: "VO", pinyin: "shuā tiě bǎn", zhuyin: "ㄕㄨㄚ ㄊㄧㄝˇ ㄅㄢˇ")],
                   ja: gloss("ブラシで鉄板をこする", "scrub the griddle with a brush", "用刷子刷鐵板"))
    }

    private var old: UsageChunk {
        UsageChunk(parts: [ChunkPart(text: "蘑菇", pos: "N"), ChunkPart(text: "鐵板麵", pos: "N")],
                   ja: gloss("マッシュルームソースの鉄板焼きそば", "teppan noodles with mushroom sauce", "蘑菇鐵板麵"))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach([order, quarrel, tasty, brush, old], id: \.self) { c in
                    ChunkLineView(chunk: c, headword: "鐵板麵", target: "zh-TW").padding(.vertical, 14)
                    Divider().overlay(Theme.border)
                }
            }
            .frame(width: width)
            .padding(20)
            .background(Theme.card, in: .rect(cornerRadius: 24))
            .padding(16)
            .uiReady("preview")
        }
        .background(Theme.background)
    }
}

/// 設定 › 開発者 › 報告された誤り with made-up reports (`-uiPreview reports`): the rows as the server's answer carries them.
private struct AdminReportsPreview: View {
    private static let rows = """
    [{"id":"7a1c9e2d-0000-4000-8000-000000000001","headword":"鐵板麵","kind":"content","item":"meaning","note":"意味が「鉄板焼き」だけで、麺のことが書かれていない","status":"needs_review","outcome":"直しの案が確認を通らなかった","reporter_lang":"ja","word_id":"w-1","created_at":"2026-10-15T11:20:00Z","outcome_at":"2026-10-15T11:21:00Z"},
     {"id":"7a1c9e2d-0000-4000-8000-000000000002","headword":"珍珠奶茶","kind":"content","item":"example","note":"The example sentence uses 珍奶, not the headword.","status":"fixed","outcome":"例文を作り直した","reporter_lang":"en","word_id":"w-2","created_at":"2026-10-14T03:05:00Z","outcome_at":"2026-10-14T03:06:00Z"},
     {"id":"7a1c9e2d-0000-4000-8000-000000000003","headword":"便當","kind":"content","item":"pronunciation","note":"注音的聲調不對","status":"open","outcome":null,"reporter_lang":"zh-TW","word_id":"w-3","created_at":"2026-10-13T09:48:00Z","outcome_at":null}]
    """

    var body: some View {
        NavigationStack {
            AdminReportsView(fixture: (try? JSONDecoder().decode(JSONValue.self, from: Data(Self.rows.utf8))) ?? .array([]))
        }
    }
}

/// 設定 › 開発者 › 分析 with a made-up answer (`-uiPreview analytics…`): every section filled, names are 見本 A….
private struct AnalyticsPreview: View {
    let tab: AnalyticsTab
    private static let json = #"""
{"generated_at":"2026-11-05T04:00:00Z","today":"2026-11-05","range":30,"window":{"from":"2026-10-07","to":"2026-11-05","prev_from":"2026-09-07","prev_to":"2026-10-06"},"counted":20,"excluded":1,"app_events_since":null,"overview":{"learners":{"value":18,"prev":13,"users":["u01","u02","u03","u04","u05","u06","u07","u08","u09","u10","u11","u12","u13","u14","u15","u16","u17","u18"]},"new_users":{"value":9,"prev":7,"users":["u01","u02","u03","u04","u05","u06","u07","u08","u09"]},"catches":{"value":214,"prev":160},"reviews":{"value":1306,"prev":1490},"first_day_catch":{"value":55.6,"prev":71.4,"n":9,"prev_n":7,"users":["u01","u02","u03","u04","u05"]},"week_return":{"value":42.9,"prev":37.5,"n":7,"prev_n":8,"users":["u01","u02","u03"]}},"daily":[{"day":"2026-10-07","learners":["u05","u13","u02","u03","u04"],"catches":10,"reviews":51,"signups":["u19"]},{"day":"2026-10-08","learners":["u02","u03","u14","u18"],"catches":8,"reviews":35,"signups":[]},{"day":"2026-10-09","learners":["u18","u14","u02"],"catches":12,"reviews":39,"signups":[]},{"day":"2026-10-10","learners":["u08","u19","u02"],"catches":6,"reviews":38,"signups":["u02","u08"]},{"day":"2026-10-11","learners":["u05","u10","u14","u20","u04","u19","u17","u09","u11"],"catches":19,"reviews":66,"signups":[]},{"day":"2026-10-12","learners":["u19","u07","u12","u04","u03","u10","u01"],"catches":18,"reviews":55,"signups":[]},{"day":"2026-10-13","learners":["u18","u14","u11","u15","u17","u06","u05"],"catches":20,"reviews":54,"signups":[]},{"day":"2026-10-14","learners":["u08","u03","u10","u17","u16","u15","u06","u12","u20"],"catches":20,"reviews":82,"signups":[]},{"day":"2026-10-15","learners":["u04","u17","u14","u06"],"catches":14,"reviews":38,"signups":[]},{"day":"2026-10-16","learners":["u16","u14","u02","u03","u11"],"catches":14,"reviews":50,"signups":["u12"]},{"day":"2026-10-17","learners":["u15","u03","u19","u09","u16","u12","u11","u02"],"catches":16,"reviews":65,"signups":[]},{"day":"2026-10-18","learners":["u19","u15","u10","u13","u12","u01","u08","u06","u03"],"catches":22,"reviews":66,"signups":[]},{"day":"2026-10-19","learners":["u02","u07","u10","u05","u08","u19","u15","u16"],"catches":17,"reviews":70,"signups":[]},{"day":"2026-10-20","learners":["u18","u09","u05","u14","u19","u12","u07","u06"],"catches":21,"reviews":68,"signups":[]},{"day":"2026-10-21","learners":["u05","u03","u06","u20","u08","u11"],"catches":13,"reviews":42,"signups":[]},{"day":"2026-10-22","learners":["u19","u06","u09","u10","u01","u03","u07","u18"],"catches":20,"reviews":66,"signups":["u20"]},{"day":"2026-10-23","learners":["u17","u02","u15","u13","u20","u07"],"catches":15,"reviews":45,"signups":[]},{"day":"2026-10-24","learners":["u13","u02","u07","u03","u18","u08","u17","u19"],"catches":18,"reviews":75,"signups":[]},{"day":"2026-10-25","learners":["u04","u01","u05","u20","u12","u10"],"catches":12,"reviews":48,"signups":[]},{"day":"2026-10-26","learners":["u13","u05","u09","u12","u17","u08","u02","u14","u15","u16"],"catches":23,"reviews":85,"signups":[]},{"day":"2026-10-27","learners":["u03","u05","u04","u11","u09","u08","u14","u12"],"catches":17,"reviews":72,"signups":[]},{"day":"2026-10-28","learners":["u07","u17","u12","u05","u01","u13"],"catches":17,"reviews":50,"signups":["u03"]},{"day":"2026-10-29","learners":["u12","u06","u20","u08","u11","u16","u04","u10","u14","u18"],"catches":26,"reviews":82,"signups":[]},{"day":"2026-10-30","learners":["u08","u07","u17","u16","u12","u18","u01","u14","u05","u20","u15"],"catches":23,"reviews":96,"signups":[]},{"day":"2026-10-31","learners":["u15","u12","u19","u03","u08","u02","u04","u16","u14"],"catches":21,"reviews":82,"signups":["u07"]},{"day":"2026-11-01","learners":["u01","u16","u12","u03","u04","u15","u07","u13","u18","u19","u08"],"catches":23,"reviews":90,"signups":[]},{"day":"2026-11-02","learners":["u11","u03","u13","u15","u18","u12","u02","u17","u19","u16","u20","u01","u10"],"catches":30,"reviews":105,"signups":[]},{"day":"2026-11-03","learners":["u05","u16","u12","u20","u17","u01","u15","u13","u18","u11","u02","u09","u03"],"catches":26,"reviews":99,"signups":["u07","u20"]},{"day":"2026-11-04","learners":["u10","u17","u08","u11","u09","u16","u07","u03"],"catches":16,"reviews":67,"signups":[]},{"day":"2026-11-05","learners":["u19","u17","u14","u20","u05","u09","u03","u15","u13","u01"],"catches":26,"reviews":84,"signups":[]}],"funnel":{"worst":2,"cohort":9,"steps":[{"key":"signup","users":["u01","u02","u03","u04","u05","u06","u07","u08","u09"]},{"key":"onboarded","users":["u01","u02","u03","u04","u05","u06","u07","u08"]},{"key":"first_catch","users":["u01","u02","u03","u04","u05"]},{"key":"first_review","users":["u01","u02","u03","u04"]},{"key":"came_back","users":["u01","u02","u03"]}]},"cohorts":[{"week":"2026-09-14","size":3,"cells":[{"pct":60,"users":["u01"]},{"pct":35,"users":["u01"]},{"pct":29,"users":["u01"]},{"pct":25,"users":["u01"]},{"pct":23,"users":["u01"]},{"pct":26,"users":["u01"]},{"pct":18,"users":["u01"]},{"pct":21,"users":["u01"]}]},{"week":"2026-09-21","size":8,"cells":[{"pct":59,"users":["u01","u02","u03","u04"]},{"pct":39,"users":["u01","u02","u03"]},{"pct":34,"users":["u01","u02"]},{"pct":30,"users":["u01","u02"]},{"pct":29,"users":["u01","u02"]},{"pct":18,"users":["u01"]},{"pct":18,"users":["u01"]}]},{"week":"2026-09-28","size":4,"cells":[{"pct":68,"users":["u01","u02"]},{"pct":35,"users":["u01"]},{"pct":31,"users":["u01"]},{"pct":22,"users":["u01"]},{"pct":19,"users":["u01"]},{"pct":16,"users":["u01"]}]},{"week":"2026-10-05","size":7,"cells":[{"pct":64,"users":["u01","u02","u03","u04"]},{"pct":43,"users":["u01","u02","u03"]},{"pct":30,"users":["u01","u02"]},{"pct":30,"users":["u01","u02"]},{"pct":26,"users":["u01"]}]},{"week":"2026-10-12","size":3,"cells":[{"pct":63,"users":["u01"]},{"pct":36,"users":["u01"]},{"pct":37,"users":["u01"]},{"pct":32,"users":["u01"]}]},{"week":"2026-10-19","size":5,"cells":[{"pct":66,"users":["u01","u02","u03"]},{"pct":42,"users":["u01","u02"]},{"pct":35,"users":["u01"]}]},{"week":"2026-10-26","size":8,"cells":[{"pct":62,"users":["u01","u02","u03","u04"]},{"pct":43,"users":["u01","u02","u03"]}]},{"week":"2026-11-02","size":4,"cells":[{"pct":67,"users":["u01","u02"]}]}],"users":[{"id":"u01","name":"見本 A","avatar_url":null,"created_at":"2026-11-02T02:00:00Z","provider":"email","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"new","stopped_at":null,"catches":50,"catches_in_range":4,"reviews":93,"reviews_in_range":22,"accuracy":64,"learning_days":16,"last_active":"2026-11-05","excluded":null,"recent":[0,1,0,2,0,0,3,1,0,0,2,1,0,4]},{"id":"u02","name":"見本 B","avatar_url":null,"created_at":"2026-10-29T02:00:00Z","provider":"email","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"new","stopped_at":null,"catches":40,"catches_in_range":10,"reviews":61,"reviews_in_range":61,"accuracy":88,"learning_days":17,"last_active":"2026-11-05","excluded":null,"recent":[1,0,0,0,2,1,0,0,1,3,0,0,2,1]},{"id":"u03","name":"見本 C","avatar_url":null,"created_at":"2026-10-25T02:00:00Z","provider":"apple","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"new","stopped_at":null,"catches":36,"catches_in_range":7,"reviews":247,"reviews_in_range":24,"accuracy":72,"learning_days":2,"last_active":"2026-11-05","excluded":null,"recent":[0,0,0,1,0,0,0,2,0,0,1,0,0,0]},{"id":"u04","name":"見本 D","avatar_url":null,"created_at":"2026-10-21T02:00:00Z","provider":"email","ui_language":"zh-TW","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":50,"catches_in_range":17,"reviews":50,"reviews_in_range":3,"accuracy":59,"learning_days":15,"last_active":"2026-11-03","excluded":null,"recent":[3,2,4,1,0,2,3,1,2,0,4,2,1,3]},{"id":"u05","name":"見本 E","avatar_url":null,"created_at":"2026-10-17T02:00:00Z","provider":"email","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":21,"catches_in_range":8,"reviews":258,"reviews_in_range":57,"accuracy":87,"learning_days":18,"last_active":"2026-11-03","excluded":null,"recent":[0,1,0,2,0,0,3,1,0,0,2,1,0,4]},{"id":"u06","name":"見本 F","avatar_url":null,"created_at":"2026-10-13T02:00:00Z","provider":"email","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":52,"catches_in_range":16,"reviews":244,"reviews_in_range":33,"accuracy":90,"learning_days":29,"last_active":"2026-11-03","excluded":null,"recent":[1,0,0,0,2,1,0,0,1,3,0,0,2,1]},{"id":"u07","name":"見本 G","avatar_url":null,"created_at":"2026-10-09T02:00:00Z","provider":"apple","ui_language":"zh-TW","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":13,"catches_in_range":3,"reviews":229,"reviews_in_range":50,"accuracy":83,"learning_days":11,"last_active":"2026-11-03","excluded":null,"recent":[0,0,0,1,0,0,0,2,0,0,1,0,0,0]},{"id":"u08","name":"見本 H","avatar_url":null,"created_at":"2026-10-05T02:00:00Z","provider":"google","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":5,"catches_in_range":5,"reviews":123,"reviews_in_range":85,"accuracy":74,"learning_days":26,"last_active":"2026-11-03","excluded":null,"recent":[3,2,4,1,0,2,3,1,2,0,4,2,1,3]},{"id":"u09","name":"見本 I","avatar_url":null,"created_at":"2026-10-01T02:00:00Z","provider":"email","ui_language":"en","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":8,"catches_in_range":4,"reviews":79,"reviews_in_range":32,"accuracy":63,"learning_days":15,"last_active":"2026-11-03","excluded":null,"recent":[0,1,0,2,0,0,3,1,0,0,2,1,0,4]},{"id":"u10","name":"見本 J","avatar_url":null,"created_at":"2026-09-27T02:00:00Z","provider":"google","ui_language":"zh-TW","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":15,"catches_in_range":5,"reviews":48,"reviews_in_range":48,"accuracy":69,"learning_days":6,"last_active":"2026-11-03","excluded":null,"recent":[1,0,0,0,2,1,0,0,1,3,0,0,2,1]},{"id":"u11","name":"見本 K","avatar_url":null,"created_at":"2026-09-23T02:00:00Z","provider":"email","ui_language":"zh-TW","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"at_risk","stopped_at":null,"catches":46,"catches_in_range":10,"reviews":220,"reviews_in_range":53,"accuracy":67,"learning_days":12,"last_active":"2026-10-24","excluded":null,"recent":[0,0,0,1,0,0,0,2,0,0,1,0,0,0]},{"id":"u12","name":"見本 L","avatar_url":null,"created_at":"2026-09-19T02:00:00Z","provider":"email","ui_language":"en","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"at_risk","stopped_at":null,"catches":21,"catches_in_range":0,"reviews":47,"reviews_in_range":43,"accuracy":90,"learning_days":15,"last_active":"2026-10-24","excluded":null,"recent":[3,2,4,1,0,2,3,1,2,0,4,2,1,3]},{"id":"u13","name":"見本 M","avatar_url":null,"created_at":"2026-09-15T02:00:00Z","provider":"google","ui_language":"en","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"at_risk","stopped_at":null,"catches":29,"catches_in_range":16,"reviews":9,"reviews_in_range":9,"accuracy":73,"learning_days":17,"last_active":"2026-10-24","excluded":null,"recent":[0,1,0,2,0,0,3,1,0,0,2,1,0,4]},{"id":"u14","name":"見本 N","avatar_url":null,"created_at":"2026-09-11T02:00:00Z","provider":"apple","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"lapsed","stopped_at":null,"catches":5,"catches_in_range":2,"reviews":57,"reviews_in_range":33,"accuracy":72,"learning_days":2,"last_active":"2026-10-06","excluded":null,"recent":[1,0,0,0,2,1,0,0,1,3,0,0,2,1]},{"id":"u15","name":"見本 O","avatar_url":null,"created_at":"2026-09-07T02:00:00Z","provider":"google","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"lapsed","stopped_at":null,"catches":58,"catches_in_range":13,"reviews":92,"reviews_in_range":86,"accuracy":71,"learning_days":13,"last_active":"2026-10-06","excluded":null,"recent":[0,0,0,1,0,0,0,2,0,0,1,0,0,0]},{"id":"u16","name":"見本 P","avatar_url":null,"created_at":"2026-09-03T02:00:00Z","provider":"apple","ui_language":"zh-TW","level_now":null,"level_goal":"TOCFL-2","onboarded":false,"status":"never","stopped_at":"onboarding","catches":0,"catches_in_range":0,"reviews":0,"reviews_in_range":0,"accuracy":null,"learning_days":0,"last_active":"2026-10-27","excluded":null,"recent":[3,2,4,1,0,2,3,1,2,0,4,2,1,3]},{"id":"u17","name":"見本 Q","avatar_url":null,"created_at":"2026-08-30T02:00:00Z","provider":"google","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"never","stopped_at":"first_catch","catches":0,"catches_in_range":0,"reviews":0,"reviews_in_range":0,"accuracy":null,"learning_days":0,"last_active":"2026-10-27","excluded":null,"recent":[0,1,0,2,0,0,3,1,0,0,2,1,0,4]},{"id":"u18","name":"見本 R","avatar_url":null,"created_at":"2026-08-26T02:00:00Z","provider":"google","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":58,"catches_in_range":20,"reviews":37,"reviews_in_range":11,"accuracy":71,"learning_days":3,"last_active":"2026-11-03","excluded":null,"recent":[1,0,0,0,2,1,0,0,1,3,0,0,2,1]},{"id":"u19","name":"見本 S","avatar_url":null,"created_at":"2026-08-22T02:00:00Z","provider":"apple","ui_language":"en","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"active","stopped_at":null,"catches":39,"catches_in_range":3,"reviews":113,"reviews_in_range":58,"accuracy":55,"learning_days":11,"last_active":"2026-11-03","excluded":null,"recent":[0,0,0,1,0,0,0,2,0,0,1,0,0,0]},{"id":"u20","name":"見本 T","avatar_url":null,"created_at":"2026-08-18T02:00:00Z","provider":"google","ui_language":"ja","level_now":null,"level_goal":"TOCFL-2","onboarded":true,"status":"new","stopped_at":null,"catches":36,"catches_in_range":1,"reviews":213,"reviews_in_range":67,"accuracy":70,"learning_days":4,"last_active":"2026-11-05","excluded":null,"recent":[3,2,4,1,0,2,3,1,2,0,4,2,1,3]},{"id":"owner","name":"開発者","avatar_url":null,"created_at":"2026-06-22T02:00:00Z","provider":"google","ui_language":"ja","level_now":"TOCFL-4","level_goal":"TOCFL-6","onboarded":true,"status":"active","stopped_at":null,"catches":233,"catches_in_range":40,"reviews":898,"reviews_in_range":120,"accuracy":88,"learning_days":90,"last_active":"2026-11-05","excluded":"admin"}],"quality":{"suggest_s":{"p50":2.1,"p90":4.8,"n":186,"prev_p50":2.4},"card_s":{"p50":9.6,"p90":24.3,"n":71},"first_pick":{"pct":68.2,"n":170},"ai_errors":{"pct":1.8,"n":512},"backup_refused":3,"ai_cost_usd":{"total":1.284,"per_learner":0.071,"unpriced":12},"failures":0,"places":[{"name":"台北市 大安區","n":84},{"name":"台北市 中正區","n":52},{"name":"東京都 新宿区","n":34},{"name":"新北市 板橋區","n":21},{"name":"台北市 信義區","n":12}]},"ads":{"limit_hit":0,"offered":0,"watched":0,"failed":0},"highlights":[{"chart":"users","code":"users_never","tone":"bad","values":{"n":2,"first":1,"onboarding":1}},{"chart":"funnel","code":"funnel_drop","tone":"warn","values":{"from":"onboarded","to":"first_catch","lost":3,"of":8,"pct":38}},{"chart":"learners","code":"learners_up","tone":"good","values":{"now":18,"prev":13,"diff":5,"days":30}}],"insights":[{"chart":"learners","code":"learners_up","tone":"good","values":{"now":18,"prev":13,"diff":5,"days":30}},{"chart":"kpis","code":"first_day_catch","tone":"warn","values":{"pct":55.6,"n":9}},{"chart":"funnel","code":"funnel_drop","tone":"warn","values":{"from":"onboarded","to":"first_catch","lost":3,"of":8,"pct":38}},{"chart":"cohorts","code":"cohort_week1","tone":"good","values":{"pct":41,"n":34}},{"chart":"users","code":"users_at_risk","tone":"warn","values":{"n":3}},{"chart":"users","code":"users_never","tone":"bad","values":{"n":2,"first":1,"onboarding":1}},{"chart":"speed","code":"speed_ok","tone":"good","values":{"p50":2.1,"p90":4.8,"target":2.5,"n":186}},{"chart":"ai","code":"ai_backup_refused","tone":"bad","values":{"n":3}},{"chart":"pick","code":"first_pick","tone":"good","values":{"pct":68.2,"n":170}},{"chart":"places","code":"places_top","tone":"info","values":{"name":"台北市 大安區","n":84,"areas":5}},{"chart":"ads","code":"ads_no_data","tone":"info","values":{}}]}
"""#

    var body: some View {
        NavigationStack {
            AdminAnalyticsView(fixture: try? AnalyticsReport.decode(Data(Self.json.utf8)), startTab: tab)
        }
    }
}

/// 分析 › one person (`-uiPreview analytics-person`): a made-up learner, numbers only (no words, photos or streets).
private struct AnalyticsPersonPreview: View {
    private static let json = #"""
{"profile":{"id":"p1","display_name":"見本 L","avatar_url":null,"created_at":"2026-09-25T02:00:00+00:00","ui_language":"es","target_language":"zh-TW","level_goal":"TOCFL-5","current_level":"TOCFL-3","review_daily_limit":20,"plan":"free","onboarded":true},
"provider":"google","lastActive":"2026-11-13T05:00:00Z","status":"active","dayNumber":50,
"daily":[DAILY],
"weekly":[{"from":"2026-08-18","to":"2026-08-24","reviews":0,"accuracy":null},{"from":"2026-09-22","to":"2026-09-28","reviews":12,"accuracy":61},{"from":"2026-09-29","to":"2026-10-05","reviews":20,"accuracy":64},{"from":"2026-10-06","to":"2026-10-12","reviews":18,"accuracy":63},{"from":"2026-10-13","to":"2026-10-19","reviews":25,"accuracy":68},{"from":"2026-10-20","to":"2026-10-26","reviews":30,"accuracy":70},{"from":"2026-10-27","to":"2026-11-02","reviews":28,"accuracy":72},{"from":"2026-11-03","to":"2026-11-09","reviews":31,"accuracy":76},{"from":"2026-11-10","to":"2026-11-16","reviews":14,"accuracy":78}],
"memory":{"levels":[8,14,19,22,15,8]},
"catches":{"total":86,"last30":21,"again":9},
"streak":{"current":6,"best":11},
"review":{"total180":178,"last30":64,"correctPct":78,"cards":86,"dueNow":4,"matured":23},
"usage":{"sessions":{"sessions":74,"medianMin":9,"totalMin":690},"openDays":31},
"areas":[{"name":"台北市 大安區","n":34,"morning":12,"day":14,"night":8},{"name":"台北市 中正區","n":21,"morning":9,"day":8,"night":4},{"name":"台北市 信義區","n":12,"morning":1,"day":5,"night":6},{"name":"新北市 板橋區","n":5,"morning":0,"day":2,"night":3}],
"categories":[{"key":"drink","n":14},{"key":"food","n":12},{"key":"vehicle","n":9},{"key":"fruit","n":8},{"key":"stationery","n":7},{"key":"other","n":5}],
"heat":[[0,0,0,0,0,0,1,4,6,2,0,0,1,0,0,0,0,1,1,0,2,5,3,0],[0,0,0,0,0,0,1,5,5,1,0,0,0,1,0,0,0,0,1,1,1,4,2,0],[0,0,0,0,0,0,0,3,4,1,0,1,1,0,0,0,1,0,0,1,2,3,1,0],[0,0,0,0,0,0,1,4,6,1,0,0,1,1,0,0,0,1,0,1,3,4,2,1],[0,0,0,0,0,0,1,3,5,2,0,0,0,0,0,1,1,1,2,2,2,3,1,0],[0,0,0,0,0,0,0,0,1,2,3,4,3,2,2,3,2,1,1,2,1,1,0,0],[0,0,0,0,0,0,0,0,0,1,2,3,4,3,2,1,1,1,1,1,2,2,1,0]],
"app":{"device":{"appVersion":"1.0.7 (44)","device":"iphone","os":"26.1","lang":"es","at":"2026-11-13T05:00:00Z"},
 "tutorial":{"parts":["camera","home","dex","review","word"],"lastStep":"word_settings","lastAt":"2026-09-25T03:10:00Z","ended":1},
 "screens30":[{"key":"review","n":41},{"key":"home","n":33},{"key":"camera","n":24},{"key":"word","n":19},{"key":"dex","n":11},{"key":"settings","n":2}],
 "features30":[{"key":"pronounce","n":18},{"key":"selfie","n":8},{"key":"lasso","n":3},{"key":"search","n":2},{"key":"whole_photo","n":1}],
 "lastScreens":[{"key":"review","n":12},{"key":"home","n":7},{"key":"camera","n":3}]},
"trouble":{"aiCalls30":64,"aiFailures30":2,"aiUsd30":0.118,"failures30":0,"reports30":1}}
"""#

    /// 91 days ending 2026-11-13: quiet at first, then most days.
    private static var daily: String {
        var rows: [String] = []
        let cal = Calendar(identifier: .gregorian)
        let end = DateComponents(calendar: cal, timeZone: TimeZone(identifier: "UTC"), year: 2026, month: 11, day: 13, hour: 12).date ?? Date()
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        for i in 0..<91 {
            let d = end.addingTimeInterval(Double(i - 90) * 86_400)
            let busy: Bool = i >= 42 && (i * 7 % 10) < (i > 70 ? 8 : 6)
            let catches = busy ? (i * 3 % 4) + 1 : 0
            let reviews = busy ? (i * 5 % 9) + 2 : 0
            rows.append(#"{"day":"\#(f.string(from: d))","catches":\#(catches),"reviews":\#(reviews),"correct":\#(reviews * 3 / 4),"opens":\#(busy ? 2 : 0),"minutes":\#(busy ? 8 : 0)}"#)
        }
        return rows.joined(separator: ",")
    }

    var body: some View {
        NavigationStack {
            AdminUserDetailView(userId: "p1", name: "見本 L",  // l10n-ignore: a made-up person's name
                                fixture: try? AdminUserDetail.decode(Data(Self.json.replacingOccurrences(of: "DAILY", with: Self.daily).utf8)))
        }
    }
}

/// The Collection map of one day in Taipei (`-uiPreview map`): the timeline panel at its low height over the map —
/// one row's picture and time show, the map stays readable (owner 2026-10-15).
private struct MapPreview: View {
    private static func word(_ head: String, _ meaning: String) -> Word? {
        let obj: [String: Any] = ["id": "w-\(head)", "headword": head, "language": "zh-TW", "meaning_ja": meaning]
        return (try? JSONSerialization.data(withJSONObject: obj)).flatMap { try? JSONDecoder().decode(Word.self, from: $0) }
    }

    fileprivate static var stickers: [Sticker] {
        let day = Calendar.current.startOfDay(for: Date())
        let rows: [(String, String, Double, Double, Double, String)] = [
            ("珍珠奶茶", "タピオカミルクティー", 9.5, 25.0339, 121.5645, "信義區"),
            ("便當", "弁当", 12.25, 25.0478, 121.5170, "台北車站"),
            ("芒果冰", "マンゴーかき氷", 15.0, 25.0418, 121.5440, "大安區"),
            ("雞排", "フライドチキン", 19.5, 25.0880, 121.5240, "士林夜市"),
        ]
        return rows.enumerated().map { i, r in
            var s = Sticker(id: "map-\(i)", wordId: "w-\(r.0)", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                            caption: nil, locationName: r.5, takenAt: day.addingTimeInterval(r.2 * 3600), captureType: "photo",
                            word: word(r.0, r.1))
            s.lat = r.3
            s.lng = r.4
            return s
        }
    }

    var body: some View {
        DexMapView(stickers: Self.stickers) { _ in }
    }
}

// MARK: - Diary (2026-10-24)

/// Today's two words — 鐵板麵 with the formulas natives use it in, 芒果 — and today's page with a few lines written. Shared by
/// `-uiPreview diary` and `-uiPreview spread`.
private enum DiaryFixtures {
    static func seed(_ dex: DexStore) {
        let now = Date()
        // Times inside today and yesterday whatever the hour CI runs at (3 hours ago was yesterday before 3 a.m.).
        let today = Calendar.current.startOfDay(for: now)
        let noodles = sticker("diary-noodles", "鐵板麵", zhuyin: "ㄊㄧㄝˇ ㄅㄢˇ ㄇㄧㄢˋ", hue: 0.08, at: today.addingTimeInterval(8 * 3600),
                              place: "早餐店",
                              formulas: [[("點", "V"), ("一份", "M"), ("鐵板麵", "N")], [("鐵板麵", "N"), ("很", "Adv"), ("香", "Vs")]])
        let mango = sticker("diary-mango", "芒果", zhuyin: "ㄇㄤˊ ㄍㄨㄛˇ", hue: 0.12, at: today.addingTimeInterval(15 * 3600),
                            place: "水果攤", formulas: [[("芒果", "N"), ("很", "Adv"), ("甜", "Vs")]])
        let yesterday = today.addingTimeInterval(-86_400)
        let tea = sticker("diary-tea", "珍珠奶茶", zhuyin: "ㄓㄣ ㄓㄨ ㄋㄞˇ ㄔㄚˊ", hue: 0.07, at: yesterday.addingTimeInterval(16 * 3600),
                          place: "飲料店", formulas: [[("一杯", "M"), ("珍珠奶茶", "N")]])
        let umbrella = sticker("diary-umbrella", "雨傘", zhuyin: "ㄩˇ ㄙㄢˇ", hue: 0.62, at: yesterday.addingTimeInterval(9 * 3600),
                               place: "捷運站", formulas: [[("帶", "V"), ("雨傘", "N")]])
        dex.stickers = [mango, noodles, umbrella, tea]
        dex.hasLoaded = true

        DiaryStore.shared.seedForPreview([
            DiaryEntry(date: DiaryStore.key(now), text: "今天早餐我點一份鐵板麵，非常好吃。下午買的芒果很甜。"),  // l10n-ignore (learning-language sample)
            DiaryEntry(date: DiaryStore.key(yesterday), text: "下雨了，我忘了帶雨傘。在捷運站買了一杯珍珠奶茶。"),  // l10n-ignore (learning-language sample)
        ])
    }

    /// Today's text with two mistakes, its sentence checks and the finished correction (the correction previews).
    static func seedChecks() {
        let now = Date()
        let s1 = "今天早餐我點一份鐵板麵，非常好吃。"  // l10n-ignore (learning-language sample)
        let s2 = "下午我買了三個芒果。"  // l10n-ignore (learning-language sample)
        let s3 = "然後我去公園了玩。"  // l10n-ignore (learning-language sample)
        DiaryStore.shared.seedForPreview([DiaryEntry(date: DiaryStore.key(now), text: s1 + s2 + s3)])
        let measure = SentenceCheck.Issue(wrong: "個", fix: "顆", kind: "measure", explain: "芒果など丸い果物は「顆」で数えます。")  // l10n-ignore (learning-language sample)
        let order = SentenceCheck.Issue(wrong: "了玩", fix: "玩了", kind: "order", explain: "「了」は動作の後ろに付けます。")  // l10n-ignore (learning-language sample)
        DiaryStore.shared.seedChecksForPreview(
            [
                s1: SentenceCheck(ok: true, issues: []),
                s2: SentenceCheck(ok: false, issues: [measure], natural: "下午我買了三顆芒果。",  // l10n-ignore (learning-language sample)
                                  naturalNote: "果物は「顆」で数えると自然です。"),
                s3: SentenceCheck(ok: false, issues: [order], natural: "然後我去公園玩了。",  // l10n-ignore (learning-language sample)
                                  naturalNote: "「去＋場所＋動作＋了」の順にします。"),
            ],
            correction: DiaryCorrection(
                natural: "今天早餐我點了一份鐵板麵，非常好吃。下午我買了三顆芒果，然後去公園玩了。",  // l10n-ignore (learning-language sample)
                feedback: "その日の流れがよく伝わります。量詞と「了」の位置を意識すると、もっと自然になります。",
                mistakes: [
                    .init(wrong: "三個芒果", fix: "三顆芒果", explain: "芒果など丸い果物は「顆」で数えます。"),  // l10n-ignore (learning-language sample)
                    .init(wrong: "去公園了玩", fix: "去公園玩了", explain: "「了」は動作の後ろに付けます。"),  // l10n-ignore (learning-language sample)
                ],
                tendencies: ["量詞を「個」で済ませがち", "「了」を動詞の前に置きがち"],
                phrases: [DiaryPhrase(zh: "好好吃喔", ja: "すごくおいしい", note: "食べてすぐの気持ちを言う時")]),  // l10n-ignore (learning-language sample)
            on: now)
    }

    /// A word with a photo, a cut-out and its formulas (`usage_patterns`), kept in memory (no network in the preview).
    private static func sticker(_ id: String, _ head: String, zhuyin: String, hue: CGFloat, at: Date, place: String,
                                formulas: [[(String, String)]]) -> Sticker {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 450)).image { ctx in
            UIColor(hue: hue, saturation: 0.25, brightness: 0.95, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 450))
            UIColor(hue: hue, saturation: 0.7, brightness: 0.6, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 150, y: 90, width: 300, height: 270))
        }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let cutout = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 270), format: format).image { ctx in
            UIColor(hue: hue, saturation: 0.7, brightness: 0.6, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 300, height: 270))
        }
        ImageCache.shared.set(photo, for: "preview/\(id).jpg")
        ImageCache.shared.set(cutout, for: "preview/\(id)-cutout.png")
        let patterns: [[String: Any]] = formulas.map { parts in
            ["scene": "", "chunk": ["parts": parts.map { ["text": $0.0, "pos": $0.1] }, "ja": ""], "example": ["zh": "", "ja": ""]]
        }
        let obj: [String: Any] = [
            "id": "w-\(id)", "headword": head, "language": "zh-TW", "reading_zhuyin": zhuyin, "meaning_ja": "",
            "extras": ["explain_lang": L10n.lang, "usage_patterns": patterns],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: id, wordId: "w-\(id)", objectImageUrl: "preview/\(id).jpg", cutoutImageUrl: "preview/\(id)-cutout.png",
                       selfieImageUrl: nil, caption: nil, locationName: place, takenAt: at, captureType: "photo", word: word)
    }
}

/// `-uiPreview diary`: today's diary page as the iPhone's home opens it (a sheet).
private struct DiaryPreview: View {
    @Environment(DexStore.self) private var dex
    private let paper: PaperTone
    /// The sentence checks under a text with two mistakes in it.
    private let notes: Bool

    init(paper: PaperTone = .cream, rule: PageRule = .lined, ink: InkTone = .navy, notes: Bool = false) {
        self.paper = paper
        self.notes = notes
        UserDefaults.standard.set(paper.rawValue, forKey: PaperTone.storageKey)
        UserDefaults.standard.set(rule.rawValue, forKey: PageRule.storageKey)
        UserDefaults.standard.set(ink.rawValue, forKey: InkTone.storageKey)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DiaryPageView(day: Date(), standalone: true)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 40)
            }
            .background(PaperSurface(tone: paper, cornerRadius: 0).ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {} label: { Image(systemName: "xmark") }
                        .accessibilityLabel(L("閉じる"))
                }
            }
        }
        .environment(\.colorScheme, .light)
        .task {
            DiaryFixtures.seed(dex)
            if notes { DiaryFixtures.seedChecks() }
        }
    }
}

/// `-uiPreview diary-correction`: the finished diary's correction as the iPhone's sheet shows it.
private struct DiaryCorrectionPreview: View {
    @Environment(DexStore.self) private var dex
    @State private var seeded = false

    var body: some View {
        Group {
            if seeded, let c = DiaryStore.shared.correction(for: Date()) {
                DiaryCorrectionView(day: Date(), correction: c) {}
                    .padding(.horizontal, 20)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0xFBF8F1).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .task {
            DiaryFixtures.seed(dex)
            DiaryFixtures.seedChecks()
            seeded = true
        }
    }
}

/// `-uiPreview spread`: the home on a wide screen (the regular width class — iPhone Duo's inner display), drawn on a
/// Duo-shaped canvas (1000 × 860 pt, wider than tall as the book is held) and scaled to the simulator's width: the day's
/// paper on the left, its diary on the right, the gutter between. `held`: the book alone, yesterday's spread with its
/// right page held mid-turn under a finger (the page curl).
private struct SpreadPreview: View {
    @Environment(DexStore.self) private var dex
    var held: (direction: PageTurnDirection, progress: CGFloat, lift: CGFloat)? = nil
    var demoTurn = false
    /// 「振り返る」 open on today's left page.
    var lookBack = false
    private static var canvas: CGSize { DuoScreen.inner }
    /// The book is built once the fixtures are in (its first spread is chosen as it appears).
    @State private var seeded = false

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / Self.canvas.width
            Group {
                if !seeded {
                    Color.clear
                } else if lookBack {
                    BookSpreadView(days: AlbumDay.days(from: dex.albumStickers, today: Calendar.current.startOfDay(for: Date())),
                                   onOpen: { _ in }, onCamera: {}, showsCover: false, startsLookedBack: true)
                        .padding(24)
                        .background(HomeBackground())
                } else if held != nil || demoTurn {
                    BookSpreadView(days: AlbumDay.days(from: dex.albumStickers, today: Calendar.current.startOfDay(for: Date())),
                                   onOpen: { _ in }, onCamera: {}, startIndex: 1, showsCover: false, heldTurn: held,
                                   demoTurnAfter: demoTurn ? 2.0 : nil)
                        .padding(24)
                        .background(HomeBackground())
                } else {
                    HomeView()
                }
            }
            .environment(\.horizontalSizeClass, .regular)
            .environment(\.colorScheme, .light)
            .frame(width: Self.canvas.width, height: Self.canvas.height)
            .scaleEffect(scale, anchor: .topLeading)
            // The canvas is wider than the screen: pinned to the leading edge (centred, its scaled copy would sit off
            // the left of the screen and only its right quarter would show).
            .frame(width: geo.size.width, height: Self.canvas.height * scale, alignment: .topLeading)
            .frame(maxHeight: .infinity)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .task {
            DiaryFixtures.seed(dex)
            seeded = true
        }
    }
}

/// `-uiPreview spread-cover`: the book as it lies before it opens — the cloth cover alone in the middle, no page beside
/// it (owner 2026-10-25), shown just lifting off the block (it opens once a launch).
private struct SpreadCoverPreview: View {
    var body: some View {
        GeometryReader { geo in
            let page = CGSize(width: (geo.size.width - 48) / 2, height: min(geo.size.height * 0.5, 420))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(PaperTone.cream.edge)
                    .shadow(color: .black.opacity(0.16), radius: 18, y: 10)
                PageEdges(count: 4, edge: .trailing, tone: .cream)
                PaperSurface(tone: .cream, spine: .leading)
                BookCoverFlip(angle: -24, month: Date().formatted(.dateTime.year().month(.wide).locale(L10n.locale)), tone: .cream)
            }
            .frame(width: page.width, height: page.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(HomeBackground())
        .environment(\.colorScheme, .light)
    }
}

/// `-uiPreview diary-lookback`: 「振り返る」 as the iPhone's sheet — today's timeline, the first word open on its 使い方
/// in parts-of-speech colours.
private struct DiaryLookBackPreview: View {
    @Environment(DexStore.self) private var dex
    @State private var seeded = false

    var body: some View {
        Group {
            if seeded {
                DiaryLookBack(day: Date(), words: DiaryPageView.words(on: Date(), in: dex), focus: "鐵板麵") {}  // l10n-ignore (learning-language sample)
                    .padding(.horizontal, 20)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0xFBF8F1).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .task {
            DiaryFixtures.seed(dex)
            seeded = true
        }
    }
}

/// iPhone Duo's inner screen, open like a book (the fold down the middle), in points: 669 × 951, from Xcode 27.1's
/// iPhone Duo simulator (its inner display is 2007 × 2853 px at 3×, as CI's `duo` job reads it from simctl and a
/// developer measured it on the Apple forums, thread 847883 — Apple's spec page gives 1878 × 2670 px for the panel).
/// The simulator starts folded and cannot be unfolded from the command line (turning the outer screen off crashes its
/// system shell), so the inner screen is drawn here instead.
enum DuoScreen {
    static let inner = CGSize(width: 669, height: 951)
    /// The inner screen held sideways (owner 2026-10-29: 「見開き（横長）」).
    static let innerLandscape = CGSize(width: inner.height, height: inner.width)
}

/// A screen as iPhone Duo's inner display shows it: drawn on its size (`DuoScreen.inner`) in the regular width class
/// and scaled to the simulator's width (as `SpreadPreview` draws the book).
private struct DuoCanvas<Content: View>: View {
    /// The inner screen held sideways (`DuoScreen.innerLandscape`).
    var landscape: Bool = false
    @ViewBuilder let content: () -> Content
    private var canvas: CGSize { landscape ? DuoScreen.innerLandscape : DuoScreen.inner }

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / canvas.width
            content()
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.colorScheme, .light)
                // The word page sizes its column to its window, which here is the simulator's (narrower) one.
                .environment(\.pageWidthOverride, canvas.width)
                .frame(width: canvas.width, height: canvas.height)
                .clipped()
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geo.size.width, height: canvas.height * scale, alignment: .topLeading)
                .frame(maxHeight: .infinity)
        }
        .background(Color.black)
        .ignoresSafeArea()
    }
}

#if DEBUG
/// A word whose chunks use its short form (`-uiPreview shortform…`, owner 2026-11-21, docs/chunk-rules.md C27): 雨傘 with
/// 帶＋傘・撐＋傘・收＋傘 (`short_form` 傘). The short block is blue like the word, the note under the chunks says natives
/// shorten it, and each example is numbered under its chunk with 傘 in blue.
struct ShortFormPreview: View {
    let focus: CardSection

    private static func pick(_ ja: String, en: String, zh: String, es: String, ko: String, vi: String) -> String {
        switch L10n.lang {
        case "en": en
        case "zh-TW": zh
        case "es": es
        case "ko": ko
        case "vi": vi
        default: ja
        }
    }

    private static let readings: [Character: (String, String)] = [
        "帶": ("dài", "ㄉㄞˋ"), "撐": ("chēng", "ㄔㄥ"), "收": ("shōu", "ㄕㄡ"), "傘": ("sǎn", "ㄙㄢˇ"), "雨": ("yǔ", "ㄩˇ"),
    ]

    private static func part(_ text: String, _ pos: String, ja: String = "") -> [String: Any] {
        var p: [String: Any] = ["text": text, "pos": pos,
                                "pinyin": text.map { readings[$0]?.0 ?? "" }.joined(separator: " "),
                                "zhuyin": text.map { readings[$0]?.1 ?? "" }.joined(separator: " ")]
        if !ja.isEmpty { p["ja"] = ja }
        return p
    }

    private static var sticker: Sticker {
        let short = part("傘", "N")
        let chunks: [[String: Any]] = [
            ["parts": [part("帶", "V", ja: pick("持っていく", en: "take", zh: "帶", es: "llevar", ko: "챙기다", vi: "mang")), short],
             "ja": pick("傘を持っていく", en: "take an umbrella", zh: "帶傘", es: "llevar paraguas", ko: "우산을 챙기다", vi: "mang ô"),
             "short_form": "傘"],
            ["parts": [part("撐", "V", ja: pick("さす", en: "hold up", zh: "撐", es: "abrir", ko: "쓰다", vi: "che")), short],
             "ja": pick("傘をさす", en: "hold up an umbrella", zh: "撐傘", es: "abrir el paraguas", ko: "우산을 쓰다", vi: "che ô"),
             "short_form": "傘"],
            ["parts": [part("收", "V", ja: pick("たたむ", en: "close", zh: "收", es: "cerrar", ko: "접다", vi: "gập")), short],
             "ja": pick("傘をたたむ", en: "close an umbrella", zh: "收傘", es: "cerrar el paraguas", ko: "우산을 접다", vi: "gập ô"),
             "short_form": "傘"],
        ]
        let main = "外面在下雨，出門記得帶傘喔！"
        let words1 = ["外面", "在", "下雨", "，", "出門", "記得", "帶", "傘", "喔", "！"]
        let words2 = ["雨", "好", "大", "，", "我們", "一起", "撐", "傘", "走", "吧", "。"]
        let words3 = ["進去", "之前", "先", "收", "傘", "，", "不要", "滴", "到", "地上", "。"]
        let extra: [[String: Any]] = [
            ["zh": words2.joined(), "chunks": words2.map { ["text": $0, "pos": ""] },
             "ja": pick("雨がすごいね、一緒に傘に入って行こう。", en: "It's pouring. Let's share the umbrella.", zh: "",
                        es: "Está lloviendo mucho. Vamos juntos bajo el paraguas.", ko: "비가 많이 오네. 같이 우산 쓰고 가자.",
                        vi: "Mưa to quá, mình che ô đi chung nhé.")],
            ["zh": words3.joined(), "chunks": words3.map { ["text": $0, "pos": ""] },
             "ja": pick("入る前に傘をたたんで。床に垂れないように。", en: "Close your umbrella before going in so it doesn't drip on the floor.",
                        zh: "", es: "Cierra el paraguas antes de entrar, que no gotee en el suelo.",
                        ko: "들어가기 전에 우산 접어. 바닥에 물 떨어지지 않게.", vi: "Gập ô lại trước khi vào nhé, kẻo nhỏ nước xuống sàn.")],
        ]
        var extras: [String: Any] = ["explain_lang": L10n.lang]
        extras["usage_chunks"] = chunks
        extras["example_chunks"] = words1.map { ["text": $0, "pos": ""] }
        extras["examples_extra"] = extra
        var obj: [String: Any] = ["id": "w-umbrella", "headword": "雨傘", "language": "zh-TW", "reading_zhuyin": "ㄩˇ ㄙㄢˇ",
                                  "pinyin": "yǔsǎn", "part_of_speech": "N"]
        obj["meaning_ja"] = pick("傘", en: "umbrella", zh: "下雨時撐的傘", es: "paraguas", ko: "우산", vi: "ô")
        obj["example_sentence"] = main
        obj["example_translation"] = pick("外は雨だよ。出かけるなら傘を忘れないでね！", en: "It's raining out. Don't forget your umbrella!",
                                          zh: "", es: "Está lloviendo. ¡No olvides el paraguas al salir!",
                                          ko: "밖에 비 와. 나갈 때 우산 꼭 챙겨!", vi: "Ngoài trời đang mưa, ra ngoài nhớ mang ô nhé!")
        obj["extras"] = extras
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "shortform", wordId: "w-umbrella", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var body: some View {
        WordDetailView(sticker: Self.sticker, previewFocus: focus)
    }
}

/// The word page of 版25 with the mock's own word (`-uiPreview word25…`, docs/word-detail-design.md §12): 水晶手鍊 with
/// five chunks (notes, two swappable), three examples that use chunks 1, 2 and 5, a measure word, related words with their
/// short meanings, and a Taiwan memo — in each display language's own words, through the same reader-language filter as
/// real cards. CI photographs it next to the mock (https://claude.ai/artifact/GWwf6QQp7KQjZSG3tM9g3N).
struct Word25Preview: View {
    let focus: CardSection?
    var panel: Bool = false

    /// `variant`: which part to show and how (the scene name after 「word25-」).
    init(variant: String) {
        let d = UserDefaults.standard
        d.set(variant.contains("pinyin") ? "pinyin" : "zhuyin", forKey: "reading.pref")
        d.set(variant.contains("xl") ? 1.3 : variant.contains("small") ? 0.85 : 1.0, forKey: "detail.textScale")
        d.set(variant.contains("review"), forKey: "detail.review")
        d.set(variant.contains("reviewzh") ? ReviewHide.target.rawValue : ReviewHide.translation.rawValue, forKey: "detail.reviewHide")
        // The first-swap hint only on the chunks' own shot.
        d.set(!(variant == "chunks" || variant == "coach"), forKey: "coach.chunkSwap")
        panel = variant == "panel"
        // No server here: the examples' readings (shown with ピンイン) come from the preview's own table.
        SentenceReadings.shared.seedForPreview(Self.demoReadings([
            "我每天都戴水晶手鍊，聽說可以帶來好運。", "老闆說這條水晶手鍊招財，我就買了。", "你看這條水晶手鍊很精緻，送你！",
        ]))
        focus = switch variant {
        case "chunks", "coach", "pinyin", "review", "reviewzh": .usageChunks
        case "examples", "pinyinex", "xl", "small": .example
        case "related": .relatedWords
        case "memo": .taiwanNote
        case "links": .realUsage
        default: nil
        }
    }

    private static func pick(_ ja: String, en: String, zh: String, es: String, ko: String, vi: String) -> String {
        switch L10n.lang {
        case "en": en
        case "zh-TW": zh
        case "es": es
        case "ko": ko
        case "vi": vi
        default: ja
        }
    }

    private static let readings: [Character: (String, String)] = [
        "水": ("shuǐ", "ㄕㄨㄟˇ"), "晶": ("jīng", "ㄐㄧㄥ"), "手": ("shǒu", "ㄕㄡˇ"), "鍊": ("liàn", "ㄌㄧㄢˋ"), "戴": ("dài", "ㄉㄞˋ"),
        "招": ("zhāo", "ㄓㄠ"), "財": ("cái", "ㄘㄞˊ"), "斷": ("duàn", "ㄉㄨㄢˋ"), "了": ("le", "˙ㄌㄜ"), "要": ("yào", "ㄧㄠˋ"),
        "消": ("xiāo", "ㄒㄧㄠ"), "磁": ("cí", "ㄘˊ"), "桃": ("táo", "ㄊㄠˊ"), "花": ("huā", "ㄏㄨㄚ"), "擋": ("dǎng", "ㄉㄤˇ"),
        "煞": ("shà", "ㄕㄚˋ"), "鬆": ("sōng", "ㄙㄨㄥ"), "壞": ("huài", "ㄏㄨㄞˋ"), "很": ("hěn", "ㄏㄣˇ"), "精": ("jīng", "ㄐㄧㄥ"), "緻": ("zhì", "ㄓˋ"),
    ]

    /// A block with its reading, one syllable per character.
    private static func part(_ text: String, _ pos: String, ja: String = "", alts: [(String, String)] = []) -> [String: Any] {
        let py = text.map { readings[$0]?.0 ?? "" }.joined(separator: " ")
        let zy = text.map { readings[$0]?.1 ?? "" }.joined(separator: " ")
        var p: [String: Any] = ["text": text, "pos": pos, "pinyin": py, "zhuyin": zy]
        if !ja.isEmpty { p["ja"] = ja }
        if !alts.isEmpty {
            p["slot"] = true
            p["alts"] = alts.map { a -> [String: Any] in
                ["text": a.0, "ja": a.1, "pinyin": a.0.map { readings[$0]?.0 ?? "" }.joined(separator: " "),
                 "zhuyin": a.0.map { readings[$0]?.1 ?? "" }.joined(separator: " ")]
            }
        }
        return p
    }

    private static var sticker: Sticker {
        let hw = part("水晶手鍊", "N")
        var chunks: [[String: Any]] = []
        chunks.append(["parts": [part("戴", "V", ja: pick("つける", en: "wear", zh: "戴", es: "llevar", ko: "차다", vi: "đeo")), hw],
         "ja": pick("水晶ブレスレットをつける", en: "wear a crystal bracelet", zh: "戴水晶手鍊", es: "llevar una pulsera de cristal",
                    ko: "크리스털 팔찌를 차다", vi: "đeo vòng tay pha lê"),
         "note": pick("戴 は身につける物ぜんぶ（指輪・時計・帽子も）。服と靴だけは 穿。",
                      en: "戴 is for anything you put on — rings, watches, hats. Only clothes and shoes take 穿.",
                      zh: "戴用在身上配戴的東西（戒指、手錶、帽子）。衣服和鞋子才用穿。",
                      es: "戴 sirve para todo lo que te pones: anillos, relojes, gorros. Solo la ropa y los zapatos usan 穿.",
                      ko: "戴는 반지·시계·모자처럼 몸에 다는 것 전부. 옷과 신발만 穿.",
                      vi: "戴 dùng cho mọi thứ đeo trên người: nhẫn, đồng hồ, mũ. Chỉ quần áo và giày mới dùng 穿.")])
        chunks.append(["parts": [hw, part("招財", "Vi", ja: pick("金運を呼ぶ", en: "bring wealth", zh: "招財", es: "atraer dinero", ko: "재물운을 부르다", vi: "chiêu tài"),
                            alts: [("招桃花", pick("恋愛運を呼ぶ", en: "bring love", zh: "招桃花", es: "atraer el amor", ko: "연애운을 부르다", vi: "chiêu đào hoa")),
                                   ("擋煞", pick("厄を除ける", en: "ward off bad luck", zh: "擋煞", es: "alejar la mala suerte", ko: "액운을 막다", vi: "trừ tà"))])],
         "ja": pick("水晶ブレスレットが金運を呼ぶ", en: "the crystal bracelet will bring wealth", zh: "水晶手鍊招財",
                    es: "la pulsera de cristal atrae dinero", ko: "크리스털 팔찌가 재물운을 부르다", vi: "vòng tay pha lê chiêu tài"),
         "note": pick("効き目を言う決まった形。招財＝金運、招桃花＝恋愛運、擋煞＝厄除け。",
                      en: "The set way to say what it does: 招財 wealth, 招桃花 love, 擋煞 protection.",
                      zh: "說效果的固定說法：招財是財運，招桃花是桃花運，擋煞是避邪。",
                      es: "La forma fija de decir para qué sirve: 招財 dinero, 招桃花 amor, 擋煞 protección.",
                      ko: "효과를 말하는 정해진 표현. 招財 재물운, 招桃花 연애운, 擋煞 액막이.",
                      vi: "Cách nói cố định về tác dụng: 招財 tài lộc, 招桃花 tình duyên, 擋煞 trừ tà.")])
        chunks.append(["parts": [hw, part("斷了", "V", ja: pick("切れた", en: "broke", zh: "斷了", es: "se rompió", ko: "끊어졌다", vi: "bị đứt"),
                            alts: [("鬆了", pick("緩んだ", en: "came loose", zh: "鬆了", es: "se aflojó", ko: "느슨해졌다", vi: "bị lỏng")),
                                   ("壞了", pick("壊れた", en: "broke down", zh: "壞了", es: "se estropeó", ko: "망가졌다", vi: "bị hỏng"))])],
         "ja": pick("水晶ブレスレットが切れた", en: "the crystal bracelet broke", zh: "水晶手鍊斷了",
                    es: "la pulsera de cristal se rompió", ko: "크리스털 팔찌가 끊어졌다", vi: "vòng tay pha lê bị đứt")])
        chunks.append(["parts": [hw, part("要", "Vaux"), part("消磁", "V", ja: pick("浄化", en: "cleansing", zh: "消磁", es: "limpieza", ko: "정화", vi: "tẩy uế"))],
         "ja": pick("水晶ブレスレットは浄化が必要", en: "the crystal bracelet needs cleansing", zh: "水晶手鍊要消磁",
                    es: "la pulsera de cristal necesita limpieza", ko: "크리스털 팔찌는 정화가 필요하다", vi: "vòng tay pha lê cần tẩy uế")])
        chunks.append(["parts": [hw, part("很", "Adv"), part("精緻", "Vs", ja: pick("精巧", en: "finely made", zh: "精緻", es: "fina", ko: "정교하다", vi: "tinh xảo"))],
         "ja": pick("水晶ブレスレットがとても精巧だ", en: "the crystal bracelet is finely made", zh: "水晶手鍊很精緻",
                    es: "la pulsera de cristal es muy fina", ko: "크리스털 팔찌가 아주 정교하다", vi: "vòng tay pha lê rất tinh xảo")])
        let words1 = ["我", "每天", "都", "戴", "水晶手鍊", "，", "聽說", "可以", "帶來", "好運", "。"]
        let words2 = ["老闆", "說", "這條", "水晶手鍊", "招財", "，", "我", "就", "買了", "。"]
        let words3 = ["你", "看", "這條", "水晶手鍊", "很", "精緻", "，", "送", "你", "！"]
        let tr2 = pick("店主がこの水晶ブレスは金運を呼ぶって言うから、買っちゃった。", en: "The shop owner said this crystal bracelet brings wealth, so I bought it.",
                       zh: "", es: "El dueño dijo que esta pulsera atrae dinero, así que la compré.",
                       ko: "사장님이 이 팔찌가 재물운을 부른다고 해서 샀어.", vi: "Chủ tiệm nói vòng này chiêu tài nên mình mua luôn.")
        let tr3 = pick("見て、この水晶ブレス、すごくきれいな作りでしょ。あげる！", en: "Look, this crystal bracelet is so finely made. It's for you!",
                       zh: "", es: "Mira, esta pulsera de cristal es muy fina. ¡Es para ti!",
                       ko: "봐, 이 크리스털 팔찌 정말 정교하지? 너 줄게!", vi: "Nhìn này, vòng tay pha lê này tinh xảo ghê. Tặng bạn!")
        let extraExamples: [[String: Any]] = [
            ["zh": words2.joined(), "ja": tr2, "chunks": words2.map { ["text": $0, "pos": ""] }],
            ["zh": words3.joined(), "ja": tr3, "chunks": words3.map { ["text": $0, "pos": ""] }],
        ]
        let measureNote = pick("紐状や細長いもの、ブレスレットやネックレスを数える時に最も一般的。",
                               en: "The usual measure word for long, thin things such as bracelets and necklaces.",
                               zh: "數手鍊、項鍊這類細長的東西時最常用。",
                               es: "El clasificador habitual para cosas largas y finas, como pulseras y collares.",
                               ko: "팔찌·목걸이처럼 가늘고 긴 것을 셀 때 가장 흔한 양사.",
                               vi: "Lượng từ thường dùng cho vật dài, mảnh như vòng tay, dây chuyền.")
        let measures: [[String: Any]] = [["word": "一條", "zhuyin": "ㄧˋ ㄊㄧㄠˊ", "pinyin": "yì tiáo", "note": measureNote]]
        var related: [[String: Any]] = []
        related.append(["word": "手環", "kind": "syn", "reading": "ㄕㄡˇ ㄏㄨㄢˊ",
                        "gloss": pick("ブレスレット", en: "bracelet", zh: "手環", es: "pulsera", ko: "팔찌", vi: "vòng tay"),
                        "note": pick("腕輪全般（スマートウォッチの「智慧手環」も）。水晶手鍊 は天然石を糸に通した物に限る。",
                                     en: "Any wristband (a smart band is 智慧手環 too). 水晶手鍊 is only beads strung on a cord.",
                                     zh: "泛指手上戴的環（智慧手環也是）。水晶手鍊只指用線串起的天然石。",
                                     es: "Cualquier brazalete (una pulsera inteligente es 智慧手環). 水晶手鍊 es solo de cuentas en un hilo.",
                                     ko: "손목에 차는 것 전반(스마트 밴드 智慧手環도). 水晶手鍊는 실에 꿴 천연석만.",
                                     vi: "Mọi loại vòng đeo tay (vòng thông minh 智慧手環 cũng vậy). 水晶手鍊 chỉ là đá xâu dây.")])
        related.append(["word": "寶石", "kind": "rel", "reading": "ㄅㄠˇ ㄕˊ",
                        "gloss": pick("宝石", en: "gem", zh: "寶石", es: "piedra preciosa", ko: "보석", vi: "đá quý"),
                        "note": pick("宝石全般を指す。水晶も含まれるが、より高価なものを指すことが多い。",
                                     en: "Gems in general. Crystal counts, but it usually means something pricier.",
                                     zh: "泛指寶石。水晶也算，但多半指更貴的。",
                                     es: "Piedras preciosas en general. El cristal cuenta, pero suele indicar algo más caro.",
                                     ko: "보석 전반. 수정도 들지만 더 비싼 것을 가리킬 때가 많다.",
                                     vi: "Đá quý nói chung. Pha lê cũng tính, nhưng thường chỉ thứ đắt hơn.")])
        related.append(["word": "珠寶", "kind": "rel", "reading": "ㄓㄨ ㄅㄠˇ",
                        "gloss": pick("ジュエリー", en: "jewelry", zh: "珠寶", es: "joyería", ko: "주얼리", vi: "trang sức"),
                        "note": pick("ジュエリー全般。水晶手鍊よりも高級な貴金属製品を指す傾向がある。",
                                     en: "Jewelry in general; it tends to mean precious-metal pieces, pricier than a 水晶手鍊.",
                                     zh: "泛指珠寶首飾，多半指比水晶手鍊更貴的貴金屬飾品。",
                                     es: "Joyería en general; suele indicar piezas de metal precioso, más caras que un 水晶手鍊.",
                                     ko: "주얼리 전반. 水晶手鍊보다 비싼 귀금속 제품을 가리키는 경향이 있다.",
                                     vi: "Trang sức nói chung; thường chỉ đồ kim loại quý, đắt hơn 水晶手鍊.")])
        related.append(["word": "手錶", "kind": "rel", "reading": "ㄕㄡˇ ㄅㄧㄠˇ",
                        "gloss": pick("腕時計", en: "watch", zh: "手錶", es: "reloj", ko: "손목시계", vi: "đồng hồ đeo tay"),
                        "note": pick("腕時計。ブレスレットと一緒に重ね付けされることが多い。",
                                     en: "A wristwatch, often worn together with bracelets.",
                                     zh: "手錶，常和手鍊一起戴。",
                                     es: "Un reloj de pulsera, que a menudo se lleva junto con pulseras.",
                                     ko: "손목시계. 팔찌와 함께 겹쳐 차는 경우가 많다.",
                                     vi: "Đồng hồ đeo tay, hay đeo chung với vòng.")])
        let memo = pick("台湾では風水や運勢に関心が高く、水晶手鍊は単なるアクセサリーではなく**「開運アイテム」**として選ぶ人が非常に多い。**左手はエネルギーを取り入れ、右手は不要なものを出す**という説があり、着ける手を変える習慣もある。",
                        en: "In Taiwan many people care about feng shui and luck, so a crystal bracelet is often chosen as **a lucky charm**, not just an accessory. Some say the left hand takes energy in and the right lets it out, so people switch hands.",
                        zh: "台灣人很在意風水和運勢，很多人把水晶手鍊當成**開運小物**，而不只是飾品。有一說是左手吸收能量、右手排出不要的東西，所以有人會換手戴。",
                        es: "En Taiwán interesan mucho el feng shui y la suerte, así que muchos eligen la pulsera de cristal como **amuleto** y no solo como accesorio. Se dice que la mano izquierda recibe energía y la derecha la suelta.",
                        ko: "대만에서는 풍수와 운세에 관심이 많아 수정 팔찌를 액세서리가 아닌 **행운 아이템**으로 고르는 사람이 많다. 왼손은 기운을 받아들이고 오른손은 내보낸다는 말이 있어 차는 손을 바꾸기도 한다.",
                        vi: "Ở Đài Loan nhiều người quan tâm phong thủy và vận may, nên vòng tay pha lê thường được chọn làm **vật cầu may** chứ không chỉ là trang sức. Có thuyết tay trái hút năng lượng, tay phải đẩy ra.")
        var extras: [String: Any] = ["explain_lang": L10n.lang]
        extras["usage_chunks"] = chunks
        extras["example_chunks"] = words1.map { ["text": $0, "pos": ""] }
        extras["examples_extra"] = extraExamples
        extras["measure_words"] = measures
        extras["related_words"] = related
        extras["taiwan_note"] = memo
        let meaning = pick("水晶ブレスレット", en: "crystal bracelet", zh: "用水晶串成的手鍊", es: "pulsera de cristal", ko: "크리스털 팔찌", vi: "vòng tay pha lê")
        let tr1 = pick("毎日水晶のブレスレットをつけてるの。運を呼ぶって聞いて。", en: "I wear a crystal bracelet every day. They say it brings good luck.",
                       zh: "", es: "Llevo una pulsera de cristal todos los días. Dicen que trae buena suerte.",
                       ko: "매일 크리스털 팔찌를 차고 있어. 행운을 불러온대.", vi: "Ngày nào mình cũng đeo vòng tay pha lê. Nghe nói nó mang lại may mắn.")
        var obj: [String: Any] = ["id": "w-crystal", "headword": "水晶手鍊", "language": "zh-TW", "reading_zhuyin": "ㄕㄨㄟˇ ㄐㄧㄥ ㄕㄡˇ ㄌㄧㄢˋ",
                                  "pinyin": "shuǐjīng shǒuliàn", "part_of_speech": "N", "level": "TOCFL-4"]
        obj["meaning_ja"] = meaning
        obj["example_sentence"] = words1.joined()
        obj["example_translation"] = tr1
        obj["extras"] = extras
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let word = (try? JSONDecoder().decode(Word.self, from: data))
            .map { ReaderLanguage.resolve($0, explanation: nil, readerMeaning: nil, reader: L10n.lang) }
        return Sticker(id: "word25", wordId: "w-crystal", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil,
                       caption: nil, locationName: nil, takenAt: Date(), captureType: "photo", word: word)
    }

    var body: some View {
        WordDetailView(sticker: Self.sticker, previewFocus: focus, previewPanel: panel)
    }

    /// The demo server's answer to `readSentences` for this preview's sentences (the demo has no dictionary): each
    /// character with its pinyin and zhuyin, so the examples show pinyin when ピンイン is chosen. Other sentences: none.
    nonisolated static func demoReadings(_ sentences: [String]) -> [[String: Any]] {
        let table: [Character: (String, String)] = [
            "我": ("wǒ", "ㄨㄛˇ"), "每": ("měi", "ㄇㄟˇ"), "天": ("tiān", "ㄊㄧㄢ"), "都": ("dōu", "ㄉㄡ"), "戴": ("dài", "ㄉㄞˋ"),
            "水": ("shuǐ", "ㄕㄨㄟˇ"), "晶": ("jīng", "ㄐㄧㄥ"), "手": ("shǒu", "ㄕㄡˇ"), "鍊": ("liàn", "ㄌㄧㄢˋ"),
            "聽": ("tīng", "ㄊㄧㄥ"), "說": ("shuō", "ㄕㄨㄛ"), "可": ("kě", "ㄎㄜˇ"), "以": ("yǐ", "ㄧˇ"), "帶": ("dài", "ㄉㄞˋ"),
            "來": ("lái", "ㄌㄞˊ"), "好": ("hǎo", "ㄏㄠˇ"), "運": ("yùn", "ㄩㄣˋ"), "老": ("lǎo", "ㄌㄠˇ"), "闆": ("bǎn", "ㄅㄢˇ"),
            "這": ("zhè", "ㄓㄜˋ"), "條": ("tiáo", "ㄊㄧㄠˊ"), "招": ("zhāo", "ㄓㄠ"), "財": ("cái", "ㄘㄞˊ"), "就": ("jiù", "ㄐㄧㄡˋ"),
            "買": ("mǎi", "ㄇㄞˇ"), "了": ("le", "˙ㄌㄜ"), "你": ("nǐ", "ㄋㄧˇ"), "看": ("kàn", "ㄎㄢˋ"), "很": ("hěn", "ㄏㄣˇ"),
            "精": ("jīng", "ㄐㄧㄥ"), "緻": ("zhì", "ㄓˋ"), "送": ("sòng", "ㄙㄨㄥˋ"),
        ]
        return sentences.compactMap { s -> [String: Any]? in
            guard s.contains("水晶手鍊") else { return nil }
            let units: [[String: Any]] = s.map { c in
                guard let r = table[c] else { return ["char": String(c), "pinyin": NSNull(), "zhuyin": NSNull()] }
                return ["char": String(c), "pinyin": r.0, "zhuyin": r.1]
            }
            return ["sentence": s, "units": units]
        }
    }
}

/// 復習で発音の結果 (`SpeakFeedbackView`) on a fixed try of 地圖 dì tú: the 2nd tone of 圖 rises too little and its t has
/// almost no breath; or ("good") every syllable in range. Built from numbers, no audio, so the screenshot is the same
/// every run and goes through the real diagnosis.
struct SpeakFeedbackPreview: View {
    var good = false
    var scrollTo: String? = nil

    static let word = WordTones(headword: "地圖", syllables: [
        WordTones.Syllable(char: "地", pinyin: "dì", tone: 4),
        WordTones.Syllable(char: "圖", pinyin: "tú", tone: 2),
    ])

    static func ramp(_ from: Double, _ to: Double, bend: Double = 0) -> [Double] {
        (0..<ProsodyAnalyzer.points).map { k in
            let t = Double(k) / Double(ProsodyAnalyzer.points - 1)
            return from + (to - from) * t + bend * t * (1 - t)
        }
    }

    static let loud: [Double] = [-7, -3, -1, 0, -1, -2, -3, -5, -8, -12]

    static func take(_ fall: (Double, Double), _ rise: (Double, Double), times: (Double, Double, Double, Double),
                     jitter: Double = 0) -> [NormalizedSyllable] {
        let d0 = times.1 - times.0, d1 = times.3 - times.2
        return [
            NormalizedSyllable(levels: ramp(fall.0 + jitter, fall.1 - jitter, bend: 0.3), loudness: loud,
                               share: d0 / (d0 + d1), duration: d0, meanLoudness: -3.5, start: times.0, end: times.1),
            NormalizedSyllable(levels: ramp(rise.0 - jitter, rise.1 + jitter, bend: -0.4), loudness: loud,
                               share: d1 / (d0 + d1), duration: d1, meanLoudness: -4, start: times.2, end: times.3),
        ]
    }

    static var band: ProsodyBand? {
        ProsodyBand([
            take((4.6, 1.9), (2.3, 4.3), times: (0, 0.22, 0.30, 0.62)),
            take((4.4, 1.7), (2.2, 4.1), times: (0, 0.24, 0.31, 0.66), jitter: 0.15),
            take((4.8, 2.0), (2.4, 4.4), times: (0, 0.21, 0.28, 0.58), jitter: -0.1),
        ])
    }

    static func verdict(good: Bool) -> SpeakVerdict? {
        guard let band else { return nil }
        let take = good ? Self.take((4.5, 1.9), (2.4, 3.9), times: (0, 0.24, 0.32, 0.66))
                        : Self.take((4.4, 2.0), (2.7, 3.1), times: (0, 0.25, 0.33, 0.72))
        guard let score = ProsodyScore.score(take, against: band) else { return nil }
        let breaths = [
            ConsonantScore.Breath(kind: .unaspirated, initial: "d", vot: 0.012, judged: .right),
            ConsonantScore.Breath(kind: .aspirated, initial: "t", vot: good ? 0.066 : 0.018, judged: good ? .right : .tooShort),
        ]
        var trace: [Double?] = []
        for (i, s) in take.enumerated() {
            if i > 0 { trace += Array(repeating: nil, count: Int(((s.start - take[i - 1].end) / ProsodyAnalyzer.frameSeconds).rounded())) }
            let frames = max(2, Int((s.duration / ProsodyAnalyzer.frameSeconds).rounded()))
            for f in 0..<frames {
                let x = Double(f) / Double(frames - 1) * Double(s.levels.count - 1)
                let lo = Int(x), hi = min(lo + 1, s.levels.count - 1)
                trace.append(s.levels[lo] + (s.levels[hi] - s.levels[lo]) * (x - Double(lo)))
            }
        }
        let diagnosis = SpeakDiagnosis.make(take: take, band: band, score: score, word: word, breaths: breaths)
        return SpeakVerdict(score: score, heard: .word, take: take, trace: trace,
                            consonant: ConsonantScore.average(breaths.map(\.score)), consonants: breaths.map(\.score),
                            breaths: breaths, diagnosis: diagnosis)
    }

    /// The try before (the hexagon's ▲ / ▼, 「前回 68 → 75」).
    static func before(good: Bool) -> [PronunciationSkill: Int] {
        good ? [.tone: 84, .consonant: 92, .stress: 90, .rhythm: 86] : [.tone: 50, .consonant: 76, .stress: 86, .rhythm: 80]
    }

    var body: some View {
        if let verdict = Self.verdict(good: good) {
            SpeakFeedbackPage(verdict: verdict, word: Self.word, band: Self.band,
                              source: .natives(speakers: 3, recordings: 9, sameWord: true),
                              samples: [], previous: good ? 88 : 68, previousElements: Self.before(good: good),
                              count: "3 / 8", startAt: scrollTo) {}
        }
    }
}

/// 復習で声に出して答えた時の3つの結果 (SpeakGate, 2026-12-06): 合格、もう一度（声調が別に聞こえた）、不正解（別の言葉に
/// 聞こえた）. The checks are the real `SpeakGate.check` on fixed tries of 地圖 with what the recognition wrote set by hand.
struct SpeakGatePreview: View {
    var body: some View {
        let word = SpeakFeedbackPreview.word
        let good = SpeakFeedbackPreview.verdict(good: true)
        var toneOff = SpeakFeedbackPreview.verdict(good: false)
        toneOff?.heard = .other("地土")
        var otherWord = SpeakFeedbackPreview.verdict(good: false)
        otherWord?.heard = .other("地球")
        let rows: [(SpeakVerdict?, SpeakGate.Step)] = [(good, .next), (toneOff, .again(left: 2)), (otherWord, .wrong)]
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(rows.indices, id: \.self) { i in
                    if let v = rows[i].0 {
                        SpeakGateBadge(check: SpeakGate.check(v, word: word), step: rows[i].1, onDetails: {})
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// 「台湾の人には、こう聞こえました」と原因 (ToneTriage, 2026-12-07): before the check, a tone remembered wrong, and a
/// pair not heard (with the tone not known either), on fixed slips of 地圖 and 你好.
struct ToneCausePreview: View {
    @State private var player = LabPlayer()

    var body: some View {
        let map = SpeakFeedbackPreview.word
        let hello = WordTones(headword: "你好", syllables: [
            WordTones.Syllable(char: "你", pinyin: "nǐ", tone: 3), WordTones.Syllable(char: "好", pinyin: "hǎo", tone: 3),
        ])
        let now = Date()
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let slip = ToneSlip.make(word: map, syllable: 1, heard: 3) {
                    ToneHeardCard(slip: slip, word: map, player: player)
                    ToneHeardCard(slip: slip, word: map, player: player,
                                  preset: ToneTriage.Finding(slip: slip, cause: .hearing, also: .memory, asked: true, at: now))
                }
                if let slip = ToneSlip.make(word: hello, syllable: 0, heard: 3) {
                    ToneHeardCard(slip: slip, word: hello, player: player,
                                  preset: ToneTriage.Finding(slip: slip, cause: .rule, also: nil, asked: false, at: now))
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// 「声調を覚えているか」 (ToneMemory, 2026-12-07): the first of two fixed words, before the answer.
struct ToneRecallPreview: View {
    var body: some View {
        let words = [
            ReviewSpeak.Source(stickerId: "p1", headword: "地圖", zhuyin: nil, pinyin: "dìtú", meaning: "", chunks: []),
            ReviewSpeak.Source(stickerId: "p2", headword: "學校", zhuyin: nil, pinyin: "xuéxiào", meaning: "", chunks: []),
        ]
        return ScrollView {
            ToneRecallCard(words: words)
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// 「聞き分けの練習」 (TonePairDrill, 2026-12-07) on the 2nd and 3rd tones, without sound: a fixed word (the 2nd tone
/// played, the 3rd chosen), or one of the learner's words with its last syllable asked.
struct TonePairPreview: View {
    let own: Bool

    var body: some View {
        let milk = WordTones(headword: "牛奶", syllables: [
            WordTones.Syllable(char: "牛", pinyin: "niú", tone: 2), WordTones.Syllable(char: "奶", pinyin: "nǎi", tone: 3),
        ])
        var questions: [TonePairDrill.Question] = []
        if own {
            questions.append(TonePairDrill.Question(id: "own-0", kind: .own(milk, syllable: 1, moved: true), tone: 2, other: 3))
        } else if let set = TonePairDrill.sets(2, 3).first {
            questions.append(TonePairDrill.Question(id: "set-0", kind: .set(id: set.id, played: set.a, other: set.b), tone: 2, other: 3))
        }
        return TonePairDrillView(pair: (2, 3), preview: TonePairDrillView.Fixed(questions: questions, chosen: own ? nil : 3))
    }
}

/// 「変調の練習」 (ToneRuleDrill, 2026-12-07), without sound: 你好 with the first character asked (not answered), or
/// 一樣 answered with the character's own tone (wrong).
struct ToneRulePreview: View {
    let kind: ToneRuleDrill.Rule
    var chosen: Int? = nil
    var spoken: ToneRuleDrill.Spoken? = nil

    var body: some View {
        var questions: [ToneRuleDrill.Question] = []
        let headword = kind == .yi ? "一樣" : "你好"
        if let word = ToneRuleDrill.fixedWords(kind).first(where: { $0.headword == headword }),
           let ask = ToneRuleDrill.asks(word, rule: kind).first(where: { $0.changes }) {
            questions.append(ToneRuleDrill.Question(id: "fixed-0", rule: kind, word: word, ask: ask, own: false))
        }
        return ToneRuleDrillView(rule: kind, preview: ToneRuleDrillView.Fixed(questions: questions,
                                                                             chosen: chosen ?? (kind == .yi ? 1 : nil),
                                                                             spoken: spoken))
    }
}

/// 「声の動かし方の練習」 (ToneSayDrill, 2026-12-07), without sound: the pair 第1声 ＋ 第2声 on the fixed words, the
/// first before a try, or after one heard as a 3rd tone (a miss: the result line, the hint and the sketch).
struct ToneSayPreview: View {
    var heard = false

    static let target = ToneSayDrill.Target(tone: 2, neighbour: 1, before: true)

    var body: some View {
        let target = Self.target
        let items = ToneSayDrill.fixedWords(target).prefix(4).map { word in
            ToneSayDrill.Item(id: "fixed-\(word.headword)", word: word,
                              syllable: ToneSayDrill.places(word, target).first ?? 0, own: false)
        }
        let last = heard ? ToneSayDrillView.Try(outcome: .miss, heard: 3, levels: [2.6, 2.3, 2.0, 1.8, 1.7, 1.8, 2.0]) : nil
        return ToneSayDrillView(target: target, preview: ToneSayDrillView.Fixed(items: Array(items), last: last,
                                                                                tries: heard ? 1 : 0))
    }
}

/// 「発音の健康診断」 without sound or microphone: the result of a made-up learner (the 3rd tone heard and said as a
/// 2nd, the 2nd a little unsure, 不 not changed), or one question of a part.
struct CheckupPreview: View {
    var part: PronunciationCheckup.Facet? = nil

    static func spoken(_ head: String, _ tone: Int, _ wanted: [Double], heard: Int? = nil) -> [PronunciationCheckup.Result.Spoken] {
        wanted.map { PronunciationCheckup.Result.Spoken(headword: head, tone: tone, neighbour: nil, before: false,
                                                        wanted: $0, heard: $0 >= 0.05 ? tone : (heard ?? tone)) }
    }

    static var sample: PronunciationCheckup.Result {
        var r = PronunciationCheckup.Result(at: Date(timeIntervalSince1970: 1_796_688_000))
        r.heard = ["1": [1, 1, 1], "2": [2, 3, 2], "3": [2, 2, 3], "4": [4, 4, 4]]
        r.said = spoken("中文", 1, [0.8, 0.9, 0.7, 0.6]) + spoken("時間", 2, [0.6, 0.2, 0.03, 0.3], heard: 3)
            + spoken("老師", 3, [0.02, 0.01, 0.2, 0.03], heard: 2) + spoken("問題", 4, [0.8, 0.7, 0.9, 0.6])
        r.changes = ["third": true, "bu": false]
        r.recalled = ["1": [1, 1], "2": [2, 2], "3": [3, 2], "4": [4, 4]]
        return r
    }

    static var monthBefore: PronunciationCheckup.Result {
        var r = sample
        r.at = r.at.addingTimeInterval(-30 * 86_400)
        r.heard["2"] = [3, 3, 2]
        r.recalled["3"] = [2, 2]
        return r
    }

    var body: some View {
        switch part {
        case nil:
            CheckupView(preview: .result(Self.sample, previous: Self.monthBefore))
        case .listen?:
            if let set = PronunciationCheckup.fullSets.first,
               let played = set.choices.first(where: { $0.tones == [3] }) {
                let choices = set.choices.filter { $0.tones.count == 1 }.sorted { $0.tones[0] < $1.tones[0] }
                CheckupView(preview: .item(PronunciationCheckup.Item(id: "listen-0", kind: .listen(setId: set.id, played: played, choices: choices)),
                                           index: 4, of: 27))
            }
        case .say?:
            if let word = PronunciationCheckup.sayWords.first(where: { $0.headword == "蘋果" }) {
                CheckupView(preview: .item(PronunciationCheckup.Item(id: "say-0", kind: .say(word)), index: 15, of: 27))
            }
        case .recall?:
            if let word = WordTones.make(headword: "學校", zhuyin: nil, pinyin: "xué xiào") {
                CheckupView(preview: .item(PronunciationCheckup.Item(id: "recall-0", kind: .recall(word)), index: 23, of: 27))
            }
        }
    }
}

struct ToneContrastPreview: View {
    var share: Double? = nil

    var body: some View {
        let pair = ToneContrastDrill.pairs[0]
        let items = [ToneContrastDrill.Item(id: "mai-b", pair: pair, saysA: false),
                     ToneContrastDrill.Item(id: "mai-a", pair: pair, saysA: true)]
        return ToneContrastView(preview: ToneContrastView.Fixed(items: items, share: share))
    }
}

/// 指でなぞって言う: 學校 (2nd + 4th) watched, or after a try whose 2nd was drawn right and whose 4th was drawn level.
struct ToneTracePreview: View {
    var stage: ToneTraceView.Stage

    var body: some View {
        let words = [("學校", "xué xiào"), ("水餃", "shuǐ jiǎo"), ("咖啡", "kā fēi")]  // l10n-ignore
            .compactMap { WordTones.make(headword: $0.0, zhuyin: nil, pinyin: $0.1) }
        // the pad on an iPhone: 361 × 190 points, two columns
        let w: CGFloat = 361, h: CGFloat = 190
        func point(_ x: CGFloat, _ level: Double) -> CGPoint { CGPoint(x: x, y: ToneTraceView.y(level, h)) }
        let rise = (0...12).map { i in point(w * 0.08 + w * 0.36 * CGFloat(i) / 12, 2.7 + 1.8 * Double(i) / 12) }
        let flat = (0...12).map { i in point(w * 0.56 + w * 0.36 * CGFloat(i) / 12, 3.6 - 0.2 * Double(i) / 12) }
        let voice: [[Double]] = [[2.8, 2.7, 2.9, 3.5, 4.2, 4.5], [4.6, 4.2, 3.4, 2.5, 1.8, 1.5]]
        return ToneTraceView(preview: ToneTraceView.Fixed(
            words: words, stage: stage,
            stroke: stage == .result ? rise + flat : [],
            outcome: stage == .result ? ToneTrace.Outcome(drawn: [true, false], said: [true, true]) : nil,
            voice: stage == .result ? voice : []))
    }
}

/// 文を読む: an example of 咖啡, before reading, or after a slow reading with two pauses that was nearly understood.
struct SentenceReadingPreview: View {
    var result: Bool

    var body: some View {
        let text = "我每天早上都喝一杯咖啡。"  // l10n-ignore
        let translations = ["ja": "毎朝、コーヒーを1杯飲みます。", "en": "I drink a cup of coffee every morning.",  // l10n-ignore
                            "zh-TW": "", "es": "Tomo una taza de café cada mañana.",
                            "ko": "매일 아침 커피를 한 잔 마셔요.", "vi": "Sáng nào tôi cũng uống một tách cà phê."]  // l10n-ignore
        let readings: [(String, String, String)] = [
            ("我", "wǒ", "ㄨㄛˇ"), ("每", "měi", "ㄇㄟˇ"), ("天", "tiān", "ㄊㄧㄢ"), ("早", "zǎo", "ㄗㄠˇ"),  // l10n-ignore
            ("上", "shàng", "ㄕㄤˋ"), ("都", "dōu", "ㄉㄡ"), ("喝", "hē", "ㄏㄜ"), ("一", "yì", "ㄧˋ"),  // l10n-ignore
            ("杯", "bēi", "ㄅㄟ"), ("咖", "kā", "ㄎㄚ"), ("啡", "fēi", "ㄈㄟ"), ("。", "", ""),  // l10n-ignore
        ]
        let units = readings.map { SentenceUnit(char: $0.0, pinyin: $0.1.isEmpty ? nil : $0.1, zhuyin: $0.2.isEmpty ? nil : $0.2) }
        let pauses: [ClosedRange<Double>] = [0.30...0.38, 0.60...0.69]
        let mine: [Double?] = (0..<120).map { i in
            let t = Double(i) / 119
            return pauses.contains { $0.contains(t) } ? nil : 3.0 + 0.55 * sin(t * 15) - 0.5 * t
        }
        let model: [Double?] = (0..<120).map { i in
            let t = Double(i) / 119
            return 3.3 + 1.2 * sin(t * 17 + 0.4) - 0.9 * t
        }
        // Seconds of the recording: the speech from 0.2 to 4.6, the two pauses at the parts above.
        let spans = pauses.map { (0.2 + 4.4 * $0.lowerBound)...(0.2 + 4.4 * $0.upperBound) }
        let heard = "我每天早上都喝一杯"  // l10n-ignore
        let reading = SentenceReadingView.Reading(
            prosody: SentenceProsody(rate: 3.2, pauses: 2, syllables: 11, range: 5.2, start: 0.2, end: 4.6, pauseSpans: spans),
            understood: .almost, heardText: heard,
            mine: mine, pauses: pauses, samples: [], fixed: [],
            share: SentenceReading.understood(heard: heard, sentence: text).share,
            words: SentenceResultPlan.words(sentence: text, heard: heard))
        return SentenceReadingView(preview: SentenceReadingView.Fixed(
            sentences: [SentenceReading.Sentence(text: text, translation: translations[L10n.lang] ?? "", headword: "咖啡")],  // l10n-ignore
            units: [text: units], reading: result ? reading : nil, modelLine: model,
            modelProsody: SentenceProsody(rate: 4.4, pauses: 0, syllables: 11, range: 7.4, start: 0.1, end: 2.6)))
    }
}

struct SentenceReadingCardPreview: View {
    var body: some View {
        ScrollView {
            SentenceReadingCard().padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

struct ToneTraceCardPreview: View {
    var body: some View {
        ScrollView {
            ToneTraceCard().padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

struct ToneContrastCardPreview: View {
    var body: some View {
        ScrollView {
            ToneContrastCard().padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

struct CheckupCardPreview: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CheckupCard(due: true, latest: nil)
                CheckupCard(due: false, latest: CheckupPreview.sample)
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

struct ToneSayCardPreview: View {
    var body: some View {
        ScrollView {
            ToneSayCard(target: ToneSayPreview.target)
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// 「つなげても崩れない？」 (ToneCarry), without sound: two of a learner's words with a chunk each (同學 → 同學說, 咖啡 → 喝咖啡).
struct ToneCarryPreview: View {
    var result = false
    var summary = false

    static let words: [ReviewSpeak.Source] = [
        ReviewSpeak.Source(stickerId: "preview-1", headword: "同學", zhuyin: nil, pinyin: "tóng xué", meaning: L("クラスメート"), // l10n-ignore
                           chunks: [ReviewSpeak.Phrase(text: "同學說", zhuyin: "", pinyin: "tóng xué shuō", meaning: L("クラスメートが言う"))], // l10n-ignore
                           dueAt: nil),
        ReviewSpeak.Source(stickerId: "preview-2", headword: "咖啡", zhuyin: nil, pinyin: "kā fēi", meaning: L("コーヒー"), // l10n-ignore
                           chunks: [ReviewSpeak.Phrase(text: "喝咖啡", zhuyin: "", pinyin: "hē kā fēi", meaning: L("コーヒーを飲む"))], // l10n-ignore
                           dueAt: nil),
    ]

    var body: some View {
        let items = ToneCarry.items(Self.words)
        let broke = items.first.map { item in
            ToneCarryView.Done(item: item, verdict: .breaksInChunk(syllable: 1, heard: 3),
                               alone: [.clean, .clean], inChunk: [.clean, .miss, nil])
        }
        let held = items.dropFirst().first.map { item in
            ToneCarryView.Done(item: item, verdict: .holds, alone: [.clean, .clean], inChunk: [nil, .clean, .close])
        }
        return ToneCarryView(preview: items, previewDone: result ? broke : nil,
                             previewResults: summary ? [broke, held].compactMap { $0 } : nil)
    }
}

struct ToneCarryCardPreview: View {
    var body: some View {
        ScrollView {
            ToneCarryCard(words: ToneCarryPreview.words, history: [:])
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

struct ToneRuleCardPreview: View {
    var body: some View {
        ScrollView {
            ToneRuleCard(rule: .third)
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

struct TonePairCardPreview: View {
    var body: some View {
        ScrollView {
            TonePairCard(pair: (2, 3))
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// よくある間違い (PronunciationWeakness, 2026-12-06), from a fixed four weeks of marks.
struct WeaknessPreview: View {
    var body: some View {
        let report = PronunciationWeakness.Report(
            mistakes: [
                .init(kind: SpeakIssue.Kind.riseShort.rawValue, tone: 2, sound: nil, heard: nil, count: 9, share: 0.24,
                      trend: .fewer, words: ["地圖", "學校", "牛奶", "台灣"]),
                .init(kind: PronunciationHistory.Mark.heardTone, tone: 2, sound: nil, heard: "3", count: 6, share: 0.16,
                      trend: .same, words: ["學校", "牛奶"]),
                .init(kind: SpeakIssue.Kind.breathShort.rawValue, tone: nil, sound: "t", heard: nil, count: 5, share: 0.13,
                      trend: .more, words: ["地圖", "太陽", "蛋糕"]),
                .init(kind: SpeakIssue.Kind.notLowEnough.rawValue, tone: 3, sound: nil, heard: nil, count: 4, share: 0.11,
                      trend: .unknown, words: ["雨傘", "手錶"]),
            ],
            tries: 38, gateTries: 24, passRate: 0.83)
        return ScrollView {
            WeaknessCard(report: report) { _ in }
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// The explaining AI's two cards (`ExplainTryCard`, `WeekCoachCard`) with answers written in advance — the server is
/// never called. `asked: false`: the cards before the button is pressed.
struct ExplainPreview: View {
    var asked = true

    private static var tryAnswer: PronunciationExplain.TryExplanation {
        switch L10n.lang {
        case "en": .init(advice: "Start 圖 (tú) low and keep rising all the way to the end.",
                         why: "Your rise started late, so a Taiwanese listener heard something close to a 3rd tone. A 2nd tone climbs from the start.")
        case "zh-TW": .init(advice: "「圖（tú）」從低一點的地方開始，一路往上揚到最後。",  // l10n-ignore
                            why: "上揚開始得比較晚，台灣人聽起來比較像第三聲。第二聲是一開始就往上走。")  // l10n-ignore
        default: .init(advice: "「圖（tú）」は低い所から始めて、最後までしっかり上げましょう。",  // l10n-ignore
                       why: "上がり始めが遅く、台湾の人には第3声に近く聞こえました。第2声は始めから上がっていきます。")  // l10n-ignore
        }
    }

    private static var weekAnswer: PronunciationExplain.WeekExplanation {
        switch L10n.lang {
        case "en": .init(good: "Your tone score rose 6 points from last week (71 → 77).",
                         focus: "Your 2nd tone often sounds like a 3rd (5 times).",
                         why: "When the rise starts late, a Taiwanese listener hears the low, falling 3rd tone.",
                         plan: "Do one round each day, starting with 2nd-tone words.", practice: "tone_say")
        case "zh-TW": .init(good: "聲調分數比上週高了 6 分（71 → 77）。",  // l10n-ignore
                            focus: "第二聲常常聽起來像第三聲（5 次）。",  // l10n-ignore
                            why: "上揚開始得太晚，台灣人會聽成低降的第三聲。",  // l10n-ignore
                            plan: "每天練習一次，從第二聲的詞開始。", practice: "tone_say")  // l10n-ignore
        default: .init(good: "声調の点が先週より6点上がりました（71 → 77）。",  // l10n-ignore
                       focus: "第2声が第3声に聞こえることが多いです（5回）。",  // l10n-ignore
                       why: "上がり始めが遅いと、台湾の人には低く下がる第3声に聞こえます。",  // l10n-ignore
                       plan: "毎日1回、第2声の語から練習しましょう。", practice: "tone_say")  // l10n-ignore
        }
    }

    var body: some View {
        let word = SpeakFeedbackPreview.word
        let verdict = SpeakFeedbackPreview.verdict(good: false)
        let facts = PronunciationExplain.weekFacts(history: [:], listening: ListeningRecords.current, sentences: [])
        let kept = asked ? PronunciationExplainRecords.Kept(facts: facts, explanation: Self.weekAnswer,
                                                             at: Date(timeIntervalSince1970: 1_796_947_200)) : nil
        return ScrollView {
            VStack(spacing: 16) {
                if let verdict {
                    ExplainTryCard(word: word, verdict: verdict, issues: verdict.diagnosis?.issues ?? [], slip: nil,
                                   preset: asked ? Self.tryAnswer : nil)
                }
                WeekCoachCard(history: [:], preset: kept)
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// The summary after eight items, from fixed results.
struct SpeakSummaryPreview: View {
    var body: some View {
        let word = SpeakFeedbackPreview.word
        let rise = SpeakIssue(kind: .riseShort, syllable: 1, mine: 0.4, model: 2.0, cost: 0.4, skill: .tone)
        let low = SpeakIssue(kind: .notLowEnough, syllable: 0, mine: 2.6, model: 1.2, cost: 0.3, skill: .tone)
        let results: [ReviewSpeakView.ItemResult] = [
            .init(ok: false, score: 64, elements: [.tone: 58, .consonant: 35, .stress: 88, .rhythm: 81], issue: rise, word: word),
            .init(ok: true, score: 82, elements: [.tone: 79, .stress: 90, .rhythm: 86], issue: rise, word: word),
            .init(ok: true, score: 88, elements: [.tone: 86, .sandhi: 72, .stress: 91, .rhythm: 84], issue: low, word: word),
            .init(ok: true, score: 93, elements: [.tone: 94, .stress: 92, .rhythm: 90], issue: nil, word: word),
        ]
        return ScrollView {
            ReviewSpeakSummary(results: results)
                .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}
#endif
