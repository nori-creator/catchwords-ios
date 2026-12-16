#if DEBUG
import SwiftUI
import UIKit

/// 4コマ (2026-12-07) for the UI previews on CI (`wordstory`, `wordpicture-comic`): a comic drawn here stands in for the
/// server's — flat colours and symbols in a 2×2 grid with white gutters and dark outlines, the shape the picture AI is
/// asked for — and is cut by the app's own `ComicPanels`. The story and its translations are Claude's (not a textbook's).
enum ComicPreviewData {
    struct Story {
        let headword: String
        let captions: [String]
        let glosses: [String]
    }

    static var jishi: Story {
        Story(headword: "即使", captions: ["外面下大雨", "他穿上雨衣", "即使下雨，他也要跑步", "跑完了，很開心"], glosses: glosses)
    }

    static let kaishi = Story(headword: "開始", captions: ["週末到了", "他穿上運動鞋", "他開始跑步", "跑完了，很開心"], glosses: [])

    private static var glosses: [String] {
        switch L10n.lang {
        case "en": ["It's pouring outside.", "He puts on a raincoat.", "Even if it rains, he's going running.", "Done running, he's happy."]
        case "es": ["Afuera llueve a cántaros.", "Se pone un impermeable.", "Aunque llueva, va a correr.", "Terminó de correr y está feliz."]
        case "ko": ["밖에 비가 많이 와요.", "그는 우비를 입어요.", "비가 와도 그는 달리러 가요.", "다 달리고 나니 기뻐요."]
        case "vi": ["Bên ngoài mưa to.", "Anh ấy mặc áo mưa.", "Dù trời mưa, anh ấy vẫn đi chạy.", "Chạy xong, anh ấy rất vui."]
        case "zh-TW": []
        default: ["外は大雨。", "彼はレインコートを着る。", "雨でも、彼は走りに行く。", "走り終わって、うれしい。"]
        }
    }

    /// Puts the comic in place as `story.headword`'s picture (over any other picture the preview gave it) and cuts it.
    @discardableResult
    static func install(_ story: Story) -> WordPictures.Picture {
        let path = "preview/word-pictures/comic-\(story.headword.unicodeScalars.first?.value ?? 0).png"
        let picture = WordPictures.Picture(headword: story.headword, kind: "comic", captions: story.captions,
                                           url: "file:///\(path)", path: path, glosses: story.glosses.isEmpty ? nil : story.glosses)
        WordPictures.shared.preview([picture], images: [path: draw()])
        SentenceReadings.shared.seedForPreview(story.captions.map { s in
            ["sentence": s, "units": s.map { c -> [String: Any] in
                guard let r = table[c] else { return ["char": String(c), "pinyin": NSNull(), "zhuyin": NSNull()] }
                return ["char": String(c), "pinyin": r.0, "zhuyin": r.1]
            }]
        })
        return picture
    }

    private static let table: [Character: (String, String)] = [
        "外": ("wài", "ㄨㄞˋ"), "面": ("miàn", "ㄇㄧㄢˋ"), "下": ("xià", "ㄒㄧㄚˋ"), "大": ("dà", "ㄉㄚˋ"), "雨": ("yǔ", "ㄩˇ"),
        "他": ("tā", "ㄊㄚ"), "穿": ("chuān", "ㄔㄨㄢ"), "上": ("shàng", "ㄕㄤˋ"), "衣": ("yī", "ㄧ"), "即": ("jí", "ㄐㄧˊ"),
        "使": ("shǐ", "ㄕˇ"), "也": ("yě", "ㄧㄝˇ"), "要": ("yào", "ㄧㄠˋ"), "跑": ("pǎo", "ㄆㄠˇ"), "步": ("bù", "ㄅㄨˋ"),
        "完": ("wán", "ㄨㄢˊ"), "了": ("le", "˙ㄌㄜ"), "很": ("hěn", "ㄏㄣˇ"), "開": ("kāi", "ㄎㄞ"), "心": ("xīn", "ㄒㄧㄣ"),
        "週": ("zhōu", "ㄓㄡ"), "末": ("mò", "ㄇㄛˋ"), "到": ("dào", "ㄉㄠˋ"), "運": ("yùn", "ㄩㄣˋ"), "動": ("dòng", "ㄉㄨㄥˋ"),
        "鞋": ("xié", "ㄒㄧㄝˊ"), "始": ("shǐ", "ㄕˇ"),
    ]

    /// A 2×2 comic, 1024 px: four flat scenes (rain, the raincoat, running in the rain, happy at home).
    static func draw() -> UIImage {
        let side: CGFloat = 1024
        let margin: CGFloat = 18, gap: CGFloat = 26
        let cell = (side - 2 * margin - gap) / 2
        let scenes: [(UInt32, UInt32, [String])] = [
            (0xC9D6E3, 0x8FA3B8, ["cloud.heavyrain.fill", "house.fill"]),
            (0xE8DCC8, 0xB59A74, ["figure.stand", "umbrella.fill"]),
            (0xBFD3D9, 0x6F8F99, ["figure.run", "cloud.rain.fill"]),
            (0xF1E2C4, 0xD39B52, ["face.smiling.inverse", "sun.max.fill"]),
        ]
        func color(_ v: UInt32) -> UIColor {
            UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            for (i, s) in scenes.enumerated() {
                let r = CGRect(x: margin + CGFloat(i % 2) * (cell + gap), y: margin + CGFloat(i / 2) * (cell + gap), width: cell, height: cell)
                color(s.0).setFill()
                ctx.fill(r)
                // The ground.
                color(s.1).withAlphaComponent(0.55).setFill()
                ctx.fill(CGRect(x: r.minX, y: r.maxY - cell * 0.22, width: cell, height: cell * 0.22))
                for (k, name) in s.2.enumerated() {
                    let point = k == 0 ? cell * 0.34 : cell * 0.16
                    let config = UIImage.SymbolConfiguration(pointSize: point, weight: .regular)
                    guard let symbol = UIImage(systemName: name, withConfiguration: config)?
                        .withTintColor(UIColor(white: 0.22, alpha: 1), renderingMode: .alwaysOriginal) else { continue }
                    let at = k == 0
                        ? CGPoint(x: r.midX - symbol.size.width / 2, y: r.maxY - cell * 0.22 - symbol.size.height + 8)
                        : CGPoint(x: r.maxX - symbol.size.width - cell * 0.1, y: r.minY + cell * 0.1)
                    symbol.draw(at: at)
                }
                // The thin dark outline the picture AI is asked for.
                let outline = UIBezierPath(rect: r.insetBy(dx: 2, dy: 2))
                outline.lineWidth = 4
                UIColor(white: 0.15, alpha: 1).setStroke()
                outline.stroke()
            }
        }
    }
}

/// 話で見る on its third panel (the word's own): the panel large, its caption with readings, its meaning, the four.
struct WordStoryPreview: View {
    var pinyin = false
    @State private var picture: WordPictures.Picture?

    var body: some View {
        Group {
            if let picture {
                WordStorySheet(picture: picture, headword: ComicPreviewData.jishi.headword, start: 2)
            } else {
                Theme.background
            }
        }
        .task {
            if pinyin { UserDefaults.standard.set("pinyin", forKey: "reading.pref") }
            let p = ComicPreviewData.install(ComicPreviewData.jishi)
            await ComicStory.shared.load(p)
            picture = p
            try? await Task.sleep(for: .seconds(1))
            UIReady.mark("preview")
        }
    }
}

/// The word page of a word with a 4コマ: the 2×2 at the top without captions, 「話で見る」 over its foot.
struct WordPictureComicPagePreview: View {
    @Environment(DexStore.self) private var dex
    @State private var word: Sticker?

    var body: some View {
        Group {
            if let word { WordDetailView(sticker: word) } else { Color.clear }
        }
        .onAppear {
            let headword = ComicPreviewData.kaishi.headword
            var words = BooksPreviewData.words()
            if let k = words.firstIndex(where: { $0.word?.headword == headword }) {
                words[k].cutoutImageUrl = WordPicturePreviewData.crop(headword).path
            }
            dex.previewBookWords(words)
            WordPicturePreviewData.install()
            ComicPreviewData.install(ComicPreviewData.kaishi)
            word = words.first { $0.word?.headword == headword }
        }
    }
}
#endif
