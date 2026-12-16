#if DEBUG
import SwiftUI
import UIKit

/// 単語の絵 (Pro) for the UI previews on CI (`book-pictures`, `bookquiz-picture`, `wordpicture`, `wordpicture-make`):
/// pictures drawn here stand in for the server's — no AI, no network. Only their shapes matter (one square picture, or
/// two or three panels in one wide picture with a phrase under each), so they are flat colours and symbols.
enum WordPicturePreviewData {
    private struct Spec {
        let headword: String
        /// One phrase per panel (a single one for one picture).
        let captions: [String]
        /// Per panel: the symbol and how many of it.
        let panels: [(String, Int)]
        let color: UInt32
    }

    private static let specs: [Spec] = [
        Spec(headword: "減少", captions: ["很多垃圾", "少一點", "很少"],
             panels: [("trash.fill", 6), ("trash.fill", 3), ("trash.fill", 1)], color: 0xDCE8F2),
        Spec(headword: "垃圾", captions: ["垃圾"], panels: [("trash.fill", 1)], color: 0xE4ECDD),
        Spec(headword: "生活", captions: ["生活"], panels: [("house.fill", 1)], color: 0xF2E6D8),
        Spec(headword: "開始", captions: ["開始"], panels: [("flag.checkered", 1)], color: 0xE6E1F0),
        Spec(headword: "垃圾車", captions: ["垃圾車"], panels: [("truck.box.fill", 1)], color: 0xDDEBE8),
        Spec(headword: "每天", captions: ["星期一", "星期二", "星期三"],
             panels: [("sun.max.fill", 1), ("sun.max.fill", 1), ("sun.max.fill", 1)], color: 0xF4ECD2),
        Spec(headword: "晚上", captions: ["晚上"], panels: [("moon.stars.fill", 1)], color: 0xD9DEEC),
        Spec(headword: "播放", captions: ["播放"], panels: [("play.fill", 1)], color: 0xE9E2DA),
        Spec(headword: "音樂", captions: ["聽音樂", "彈音樂"], panels: [("headphones", 1), ("pianokeys", 1)], color: 0xEADDE6),
        Spec(headword: "大家", captions: ["大家"], panels: [("person.3.fill", 1)], color: 0xDFE9F0),
        Spec(headword: "聽到", captions: ["聽到"], panels: [("ear.fill", 1)], color: 0xEFE3DA),
    ]

    /// Puts the pictures in place: every preview word's but `without`, and `making` shown as being made.
    static func install(without: Set<String> = [], making: Set<String> = []) {
        var list: [WordPictures.Picture] = []
        var images: [String: UIImage] = [:]
        for (k, s) in specs.enumerated() where !without.contains(s.headword) && !making.contains(s.headword) {
            let path = "preview/word-pictures/\(k).png"
            list.append(WordPictures.Picture(headword: s.headword, kind: s.panels.count > 1 ? "panels" : "one",
                                             captions: s.captions, url: "file:///\(path)", path: path))
            images[path] = draw(s)
        }
        WordPictures.shared.preview(list, images: images, making: making)
    }

    /// The characters' crop of a word on the page (what a word read from a page shows before it has a picture).
    static func crop(_ headword: String) -> (path: String, image: UIImage) {
        let font = UIFont(name: "PingFangTC-Medium", size: 120) ?? .systemFont(ofSize: 120, weight: .medium)
        let text = NSAttributedString(string: headword, attributes: [.font: font, .foregroundColor: UIColor(white: 0.12, alpha: 1)])
        let size = text.size()
        let image = UIGraphicsImageRenderer(size: CGSize(width: size.width + 40, height: size.height + 24)).image { _ in
            text.draw(at: CGPoint(x: 20, y: 12))
        }
        let path = "preview/crops/\(headword).png"
        ImageCache.shared.set(image, for: path)
        return (path, image)
    }

    private static func draw(_ s: Spec) -> UIImage {
        let n = s.panels.count
        let height: CGFloat = 480
        let width = height * (n == 1 ? 1 : n == 2 ? 21.0 / 9.0 : 4)
        let gap: CGFloat = n == 1 ? 0 : 14
        let panelWidth = (width - gap * CGFloat(n - 1)) / CGFloat(n)
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (i, panel) in s.panels.enumerated() {
                let rect = CGRect(x: CGFloat(i) * (panelWidth + gap), y: 0, width: panelWidth, height: height)
                UIColor(red: CGFloat((s.color >> 16) & 0xFF) / 255, green: CGFloat((s.color >> 8) & 0xFF) / 255,
                        blue: CGFloat(s.color & 0xFF) / 255, alpha: 1).setFill()
                ctx.fill(rect)
                let count = panel.1
                let side = count == 1 ? min(rect.width, rect.height) * 0.5 : min(rect.width / 3.6, rect.height / 2.6)
                let config = UIImage.SymbolConfiguration(pointSize: side, weight: .regular)
                guard let symbol = UIImage(systemName: panel.0, withConfiguration: config)?
                    .withTintColor(UIColor(white: 0.25, alpha: 1), renderingMode: .alwaysOriginal) else { continue }
                let perRow = count <= 3 ? count : 3
                let rows = Int(ceil(Double(count) / Double(perRow)))
                let cell = CGSize(width: symbol.size.width * 1.25, height: symbol.size.height * 1.25)
                let origin = CGPoint(x: rect.midX - cell.width * CGFloat(perRow) / 2, y: rect.midY - cell.height * CGFloat(rows) / 2)
                for j in 0..<count {
                    let r = j / perRow, c = j % perRow
                    symbol.draw(at: CGPoint(x: origin.x + CGFloat(c) * cell.width + (cell.width - symbol.size.width) / 2,
                                            y: origin.y + CGFloat(r) * cell.height + (cell.height - symbol.size.height) / 2))
                }
            }
        }
    }
}

/// A book's page with pictures on its rows: most made, 開始 being made.
struct BookPagePicturesPreview: View {
    var body: some View {
        BookPagePreview()
            .onAppear { WordPicturePreviewData.install(making: ["開始"]) }
    }
}

/// The wordbook review's answer with the word's picture over it.
struct BookQuizPicturePreview: View {
    var body: some View {
        BookQuizPreview(scene: .answered)
            .onAppear { WordPicturePreviewData.install() }
    }
}

/// The word page of a word read from a page: with its picture (減少, three panels), or still without one (垃圾: its
/// characters' crop and 「絵を作る」).
struct WordPicturePagePreview: View {
    let made: Bool
    @Environment(DexStore.self) private var dex
    @State private var word: Sticker?

    var body: some View {
        Group {
            if let word { WordDetailView(sticker: word) } else { Color.clear }
        }
        .onAppear {
            let headword = made ? "減少" : "垃圾"
            var words = BooksPreviewData.words()
            if let k = words.firstIndex(where: { $0.word?.headword == headword }) {
                words[k].cutoutImageUrl = WordPicturePreviewData.crop(headword).path
            }
            dex.previewBookWords(words)
            WordPicturePreviewData.install(without: made ? [] : [headword])
            word = words.first { $0.word?.headword == headword }
        }
    }
}
#endif
