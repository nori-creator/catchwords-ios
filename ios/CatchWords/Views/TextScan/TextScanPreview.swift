#if DEBUG
import SwiftUI

/// The text-scan wordbook's screens for the UI previews on CI (`textscan`, `textscan-reading`): a page drawn here (so
/// every character's box is known without Vision) and the words the server would send for it.
enum TextScanPreviewData {
    static let lines = [
        "減少垃圾，從生活開始",
        "台灣的垃圾車每天晚上都會播放",
        "音樂，大家聽到音樂就把垃圾拿出",
        "來。學生做資源回收，把紙類、寶",
        "特瓶和鐵鋁罐分開。政府希望大家",
        "一起努力，讓城市更乾淨。",
    ]

    /// (headword, pinyin, zhuyin, meaning, name)
    static let words: [(String, String, String, String, Bool)] = [
        ("減少", "jiǎn shǎo", "ㄐㄧㄢˇ ㄕㄠˇ", "減らす", false),
        ("垃圾", "lè sè", "ㄌㄜˋ ㄙㄜˋ", "ごみ", false),
        ("生活", "shēng huó", "ㄕㄥ ㄏㄨㄛˊ", "生活", false),
        ("開始", "kāi shǐ", "ㄎㄞ ㄕˇ", "始める", false),
        ("台灣", "Tái wān", "ㄊㄞˊ ㄨㄢ", "台湾", true),
        ("垃圾車", "lè sè chē", "ㄌㄜˋ ㄙㄜˋ ㄔㄜ", "ごみ収集車", false),
        ("每天", "měi tiān", "ㄇㄟˇ ㄊㄧㄢ", "毎日", false),
        ("晚上", "wǎn shàng", "ㄨㄢˇ ㄕㄤˋ", "夜", false),
        ("播放", "bō fàng", "ㄅㄛ ㄈㄤˋ", "流す", false),
        ("音樂", "yīn yuè", "ㄧㄣ ㄩㄝˋ", "音楽", false),
        ("大家", "dà jiā", "ㄉㄚˋ ㄐㄧㄚ", "みんな", false),
        ("聽到", "tīng dào", "ㄊㄧㄥ ㄉㄠˋ", "聞こえる", false),
    ]

    /// The page drawn on paper, with one box per character (the page's unit square, origin at the top left).
    static func page(_ lines: [String] = lines) -> (UIImage, PageText) {
        let size = CGSize(width: 1080, height: 1440)
        let font = UIFont(name: "PingFangTC-Regular", size: 52) ?? .systemFont(ofSize: 52)
        let heading = UIFont(name: "PingFangTC-Semibold", size: 66) ?? .boldSystemFont(ofSize: 66)
        var text = ""
        var boxes: [CGRect] = []
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(red: 0.95, green: 0.93, blue: 0.87, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            var y: CGFloat = 150
            for (i, line) in lines.enumerated() {
                let f = i == 0 ? heading : font
                let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: UIColor(white: 0.12, alpha: 1)]
                var x: CGFloat = 120
                for ch in line {
                    let s = String(ch) as NSString
                    let w = s.size(withAttributes: attrs).width
                    s.draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                    // As Vision gives them on a printed page: reaching well below the characters (owner 2026-12-05) —
                    // the model fits them to the ink, as it does a real page's.
                    let r = CGRect(x: x / size.width, y: (y + f.lineHeight * 0.1) / size.height,
                                   width: w / size.width, height: f.lineHeight * 1.2 / size.height)
                    for _ in 0..<String(ch).utf16.count { boxes.append(r) }
                    x += w
                }
                text += line
                y += f.lineHeight + (i == 0 ? 70 : 42)
            }
        }
        return (image, PageText(text: text, boxes: boxes, heading: PageReader.tidyHeading(lines[0])))
    }

    /// The words placed where they are on the page, in order (each after the one before).
    static func located(_ words: [(String, String, String, String, Bool)], in page: PageText) -> [PageWord] {
        var list: [PageWord] = []
        var from = 0
        for (w, p, z, m, name) in words {
            let start = page.text.index(page.text.startIndex, offsetBy: min(from, page.text.count))
            let at = page.text.range(of: w, range: start..<page.text.endIndex)
                .map { page.text.utf16.distance(from: page.text.startIndex, to: $0.lowerBound) } ?? 0
            list.append(PageWord(headword: w, pinyin: p, zhuyin: z, meaning: m, isName: name, at: at))
            from = min(page.text.count, at + w.count)
        }
        return list
    }

    static func model(reading: Bool) -> TextScanModel {
        let (photo, page) = page()
        let list = located(Array(words.prefix(reading ? 6 : words.count)), in: page)
        let last = list.last.map { $0.at + $0.length }
        return TextScanModel.preview(photo: photo, page: page, words: list, reading: reading,
                                     next: reading ? nil : last, owned: ["生活"])
    }

    /// 連続スキャン's review with three pages (`textscan-session`): two read, the third's words coming in.
    static func session() -> TextScanSession {
        var pages: [TextScanModel] = []
        for n in 0..<DemoScan.pageCount {
            let (photo, page) = DemoScan.drawn(n)
            let all = DemoScan.model(n).script ?? []
            let last = n == DemoScan.pageCount - 1
            let list = last ? Array(all.prefix(5)) : all
            pages.append(TextScanModel.preview(photo: photo, page: page, words: list, reading: last, next: nil,
                                               owned: n == 0 ? ["生活"] : []))
        }
        return TextScanSession.preview(pages)
    }
}

struct TextScanPreview: View {
    @State private var session: TextScanSession

    init(reading: Bool) {
        _session = State(initialValue: TextScanSession.preview([TextScanPreviewData.model(reading: reading)]))
    }

    /// 連続スキャン's review over several pages.
    init(session: TextScanSession) {
        _session = State(initialValue: session)
    }

    var body: some View {
        TextScanView(session: session, onClose: {}, onSwitchToPhoto: {})
    }
}

/// 「単語帳に追加しました」 (owner 2026-12-06): the page's words flying into the book over the scan screen, or its last moment.
struct TextScanAddedPreview: View {
    let frozen: Bool
    var body: some View {
        ZStack {
            TextScanPreview(reading: false)
            BookAddedBurst(added: .init(bookId: "preview-book", title: "當代中文課程 5-1",
                                        words: ["資源回收", "環保", "垃圾", "減少", "塑膠袋", "生活"],
                                        stickerIds: (1...6).map { "s\($0)" }),
                           frozen: frozen) {}
        }
    }
}

/// 「囲んで調べる」 (owner 2026-12-05): the page full screen with 資源回收 drawn round — chosen, or looked up.
struct TextPickPreview: View {
    let found: Bool
    @State private var model = TextScanPreviewData.model(reading: false)

    var body: some View {
        let range = model.page.text.utf16Range(of: "資源回收") ?? 0..<1
        let word = PageWord(headword: "資源回收", pinyin: "zī yuán huí shōu", zhuyin: "ㄗ ㄩㄢˊ ㄏㄨㄟˊ ㄕㄡ",
                            meaning: "リサイクル", isName: false, at: range.lowerBound)
        TextPickView(model: model, focus: CGPoint(x: 0.45, y: 0.4), chosen: range, answer: found ? .added(word) : nil) {}
    }
}

extension String {
    /// Where `s` is in the string, in UTF-16 units (as the page's text counts).
    func utf16Range(of s: String) -> Range<Int>? {
        guard let r = range(of: s) else { return nil }
        let start = utf16.distance(from: startIndex, to: r.lowerBound)
        return start..<(start + s.utf16.count)
    }
}
#endif
