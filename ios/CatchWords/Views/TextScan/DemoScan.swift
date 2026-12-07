import SwiftUI
import UIKit

/// 連続スキャン played by itself on CI (`-uiDemo` with `-uiAutoScan YES`, DEBUG builds only; nothing in a release build),
/// for the owner's 完成図 (owner 2026-12-06: 「終わったら完成図を出して、確かめて」): the camera opens in 文字, three pages are
/// held under it one after another (`DemoScan`), each is taken by itself by the same rule a phone uses (`AutoShot`), their
/// words come in as the server sends them, and the review opens once the last page is taken.
nonisolated enum AutoScan {
    static var isOn: Bool {
        #if DEBUG
        return DemoBackend.isOn && UserDefaults.standard.bool(forKey: "uiAutoScan")
        #else
        return false
        #endif
    }
}

#if DEBUG
/// The pages held under the simulator's camera (it has none): where each one is at each moment (the viewfinder draws it
/// there, `DemoScanFeed`, and the scanner sees its corners there, `PageScanner.startDemo`), its photo and its words.
/// The pages are Claude's own (no textbook's).
enum DemoScan {
    /// Where a page is: its middle (0–1 of the viewfinder), its width (of the viewfinder's) and its tilt.
    struct Place: Equatable {
        let page: Int
        let centre: CGPoint
        let width: CGFloat
        let angle: Double
    }

    static let pageCount = pages.count
    /// The first page comes this long after the scanner starts…
    static let lead = 1.2
    /// …and each page has this long: it comes up from below (0.55 s), is held still (to 2.3 s), goes out to the left
    /// (to 2.8 s), then nothing until the next.
    static let period = 3.4

    static func place(at t: Double) -> Place? {
        guard t >= lead else { return nil }
        let k = t - lead
        let n = Int(k / period)
        guard n < pageCount else { return nil }
        let s = k - Double(n) * period
        let tilt = [-2.4, 1.7, -1.1][n % 3]
        let rest = CGPoint(x: 0.5, y: 0.47)
        let width: CGFloat = 0.66
        switch s {
        case ..<0.55:
            let p = 1 - pow(1 - s / 0.55, 3)
            return Place(page: n, centre: CGPoint(x: rest.x + 0.04 * (1 - p), y: rest.y + 0.8 * (1 - p)),
                         width: width, angle: tilt + 7 * (1 - p))
        case ..<2.3:
            // A hand is never quite still: a sway far under what counts as moving (`AutoShot.jitter`).
            let w = sin((s - 0.55) * 2.3) * 0.0025
            return Place(page: n, centre: CGPoint(x: rest.x + w, y: rest.y + w * 0.6), width: width, angle: tilt)
        case ..<2.8:
            let p = (s - 2.3) / 0.5
            return Place(page: n, centre: CGPoint(x: rest.x - 0.95 * p * p, y: rest.y - 0.04 * p),
                         width: width, angle: tilt - 9 * p)
        default:
            return nil
        }
    }

    /// The page's middle and size on a viewfinder of `size` (a page of the photo's shape, never taller than the
    /// viewfinder lets it be seen whole).
    static func frame(_ p: Place, in size: CGSize) -> (centre: CGPoint, size: CGSize) {
        let aspect = pageSize.height / pageSize.width
        let w = min(p.width * size.width, 0.66 * size.height / aspect)
        return (CGPoint(x: p.centre.x * size.width, y: p.centre.y * size.height), CGSize(width: w, height: w * aspect))
    }

    /// The page's corners as the camera's page detection gives them (0–1 of the viewfinder); nil while a corner is out
    /// of the picture (a page half out of view is not found).
    static func quad(_ p: Place, in size: CGSize) -> CoverCrop.Quad? {
        guard size.width > 0, size.height > 0 else { return nil }
        let f = frame(p, in: size)
        let a = p.angle * .pi / 180
        func corner(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            CGPoint(x: (f.centre.x + dx * cos(a) - dy * sin(a)) / size.width,
                    y: (f.centre.y + dx * sin(a) + dy * cos(a)) / size.height)
        }
        let hw = f.size.width / 2, hh = f.size.height / 2
        let q = CoverCrop.Quad(tl: corner(-hw, -hh), tr: corner(hw, -hh), br: corner(hw, hh), bl: corner(-hw, hh))
        guard q.corners.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return nil }
        return q
    }

    /// Each page's look in a few numbers (`PageFrames.signature`): far apart from one page to the next.
    static func signature(_ page: Int) -> [Float] {
        var seed = UInt64(page + 1) &* 0x9E37_79B9_7F4A_7C15
        var v: [Float] = (0..<144).map { _ in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int64(bitPattern: seed >> 11) % 2000) / 1000 - 1
        }
        let mean = v.reduce(0, +) / Float(v.count)
        v = v.map { $0 - mean }
        let norm = max(0.0001, sqrt(v.reduce(0) { $0 + $1 * $1 }))
        return v.map { $0 / norm }
    }

    static let pageSize = CGSize(width: 1080, height: 1440)

    /// The page's photo and its characters (drawn once).
    static func drawn(_ page: Int) -> (UIImage, PageText) {
        if let d = cache[page] { return d }
        let d = TextScanPreviewData.page(pages[page % pages.count].lines)
        cache[page] = d
        return d
    }

    static func photo(_ page: Int) -> UIImage { drawn(page).0 }

    /// The page as the camera hands it over: its characters known, its words sent one by one as the server sends them.
    static func model(_ page: Int) -> TextScanModel {
        let r = ready(page)
        let spec = pages[page % pages.count]
        return TextScanModel.scripted(photo: r.photo, page: r.text, words: TextScanPreviewData.located(spec.words, in: r.text),
                                      owned: spec.owned, thumb: r.thumb)
    }

    /// Every page drawn, its characters fitted to its ink and its small copy made — before the camera opens. On a phone
    /// these are done off the main thread (`PageReader.read`); done for the demo at the shot, on the main thread, they
    /// held the camera up to 1.6 s at each page (CI, 2026-12-06) and the recording showed a hitch no phone has.
    static func prepare() {
        for n in 0..<pageCount { _ = ready(n) }
    }

    private struct Ready {
        let photo: UIImage
        let text: PageText
        let thumb: UIImage
    }

    private static func ready(_ page: Int) -> Ready {
        if let r = prepared[page] { return r }
        let (photo, text) = drawn(page)
        let upright = PageReader.upright(photo)
        let r = Ready(photo: photo, text: text.fitted(to: PageInk.makeNow(upright)),
                      thumb: ImageTools.resized(upright, maxSide: 240, opaque: true))
        prepared[page] = r
        return r
    }

    private static var cache: [Int: (UIImage, PageText)] = [:]
    private static var prepared: [Int: Ready] = [:]

    private struct Spec {
        let lines: [String]
        /// (headword, pinyin, zhuyin, meaning, name)
        let words: [(String, String, String, String, Bool)]
        var owned: Set<String> = []
    }

    private static let pages: [Spec] = [
        Spec(lines: TextScanPreviewData.lines, words: TextScanPreviewData.words, owned: ["生活"]),
        Spec(lines: [
            "搭捷運去上課",
            "我常常搭捷運去學校，從家裡到",
            "車站走路只要五分鐘。在台北車站",
            "下車以後，我會先去便利商店買",
            "早餐。如果下雨，我就帶雨傘，",
            "不用擔心遲到。",
        ], words: [
            ("捷運", "jié yùn", "ㄐㄧㄝˊ ㄩㄣˋ", "地下鉄", false),
            ("上課", "shàng kè", "ㄕㄤˋ ㄎㄜˋ", "授業に出る", false),
            ("常常", "cháng cháng", "ㄔㄤˊ ㄔㄤˊ", "よく", false),
            ("學校", "xué xiào", "ㄒㄩㄝˊ ㄒㄧㄠˋ", "学校", false),
            ("車站", "chē zhàn", "ㄔㄜ ㄓㄢˋ", "駅", false),
            ("分鐘", "fēn zhōng", "ㄈㄣ ㄓㄨㄥ", "分（時間）", false),
            ("台北", "Tái běi", "ㄊㄞˊ ㄅㄟˇ", "台北", true),
            ("下車", "xià chē", "ㄒㄧㄚˋ ㄔㄜ", "降りる", false),
            ("便利商店", "biàn lì shāng diàn", "ㄅㄧㄢˋ ㄌㄧˋ ㄕㄤ ㄉㄧㄢˋ", "コンビニ", false),
            ("早餐", "zǎo cān", "ㄗㄠˇ ㄘㄢ", "朝ごはん", false),
            ("如果", "rú guǒ", "ㄖㄨˊ ㄍㄨㄛˇ", "もし", false),
            ("雨傘", "yǔ sǎn", "ㄩˇ ㄙㄢˇ", "傘", false),
            ("擔心", "dān xīn", "ㄉㄢ ㄒㄧㄣ", "心配する", false),
            ("遲到", "chí dào", "ㄔˊ ㄉㄠˋ", "遅刻する", false),
        ]),
        Spec(lines: [
            "週末去夜市",
            "週末的晚上，我常常跟朋友一起",
            "去夜市。我們先喝珍珠奶茶，然後",
            "買雞排和蔥抓餅。夜市的老闆都",
            "很熱情，東西也很便宜，所以每",
            "次都吃得很飽。",
        ], words: [
            ("週末", "zhōu mò", "ㄓㄡ ㄇㄛˋ", "週末", false),
            ("夜市", "yè shì", "ㄧㄝˋ ㄕˋ", "夜市", false),
            ("朋友", "péng yǒu", "ㄆㄥˊ ㄧㄡˇ", "友だち", false),
            ("一起", "yì qǐ", "ㄧˋ ㄑㄧˇ", "一緒に", false),
            ("珍珠奶茶", "zhēn zhū nǎi chá", "ㄓㄣ ㄓㄨ ㄋㄞˇ ㄔㄚˊ", "タピオカミルクティー", false),
            ("然後", "rán hòu", "ㄖㄢˊ ㄏㄡˋ", "それから", false),
            ("雞排", "jī pái", "ㄐㄧ ㄆㄞˊ", "鶏排（大きな唐揚げ）", false),
            ("蔥抓餅", "cōng zhuā bǐng", "ㄘㄨㄥ ㄓㄨㄚ ㄅㄧㄥˇ", "ねぎ入りのパイ", false),
            ("老闆", "lǎo bǎn", "ㄌㄠˇ ㄅㄢˇ", "店主", false),
            ("熱情", "rè qíng", "ㄖㄜˋ ㄑㄧㄥˊ", "親切な", false),
            ("便宜", "pián yí", "ㄆㄧㄢˊ ㄧˊ", "安い", false),
            ("所以", "suǒ yǐ", "ㄙㄨㄛˇ ㄧˇ", "だから", false),
        ]),
    ]
}

/// The simulator's viewfinder in 連続スキャン: a desk, and the pages held over it (`DemoScan.place`), drawn from the clock
/// the scanner reads them from.
struct DemoScanFeed: View {
    let scanner: PageScanner

    var body: some View {
        let on = scanner.isOn
        TimelineView(.animation(paused: !on)) { _ in
            GeometryReader { geo in
                ZStack {
                    Color(red: 0.30, green: 0.27, blue: 0.24)
                    if on, let p = DemoScan.place(at: CACurrentMediaTime() - scanner.demoStart) {
                        let f = DemoScan.frame(p, in: geo.size)
                        Image(uiImage: DemoScan.photo(p.page))
                            .resizable()
                            .frame(width: f.size.width, height: f.size.height)
                            .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                            .rotationEffect(.degrees(p.angle))
                            .position(f.centre)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
#endif
