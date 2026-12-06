import SwiftUI

/// The cloth colours a new book is bound in (one picked from its id, or the learner's choice: 表紙を変える › 色).
enum BookCloth {
    static let colors: [UInt32] = [0x2F5D50, 0x3E5C76, 0xA9432E, 0x284B86, 0x7A4E63, 0xC9932E, 0x16324F, 0xA47A4C, 0x24282D,
                                   0xE6DFD1]
    /// Light cloth takes dark ink.
    static let light: Set<UInt32> = [0xE6DFD1]

    static func value(for book: Book) -> UInt32 {
        if let s = book.coverColor, s.count == 7, let v = UInt32(s.dropFirst(), radix: 16) { return v }
        var h: UInt64 = 1469598103934665603
        for b in book.id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return colors[Int(h % UInt64(colors.count))]
    }

    static func hex(_ v: UInt32) -> String { String(format: "#%06X", v) }

    static func ink(for v: UInt32) -> Color { light.contains(v) ? Color(hex: 0x2A2622) : .white }
}

/// 「第3課 減少垃圾，從生活開始」 → label 「第3課」 and the title 「減少垃圾，從生活開始」 (the lesson's number set apart on the cover).
enum BookTitleParts {
    static func split(_ title: String) -> (label: String?, title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        if let r = t.range(of: #"^(第\s*[0-9０-９一二三四五六七八九十百]+\s*[課课冊册章單单元]+|L(esson)?\s*[0-9]+|Unit\s*[0-9]+)"#,
                           options: [.regularExpression, .caseInsensitive]) {
            let label = String(t[r]).trimmingCharacters(in: .whitespaces)
            let rest = t[r.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " 　:：・-–—"))
            if !rest.isEmpty { return (label, rest) }
        }
        return (nil, t)
    }
}

/// A book standing up: its cover (the learner's photo, or cloth with the title), the hinge along the spine, the edge of
/// its pages, and the red count of words due today.
struct BookCoverView: View {
    let book: Book
    /// The cover's width (its height is 4:3 of it).
    let width: CGFloat
    var due: Int = 0
    var showsDue = true

    @Environment(DexStore.self) private var dex: DexStore?

    private var height: CGFloat { width * 4 / 3 }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            cover
                .frame(width: width, height: height)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6,
                                                  topTrailingRadius: 6, style: .continuous))
                // The light catching the cover's edge by the spine, and the book's own shadow on the shelf's back.
                .overlay(alignment: .leading) { hinge }
                .shadow(color: .black.opacity(0.25), radius: 0.5, y: 1)
                .shadow(color: .black.opacity(0.32), radius: 6, x: 4, y: -1)
                .shadow(color: .black.opacity(0.4), radius: 5, y: 7)
                .background(alignment: .trailing) { pages }
            if showsDue && due > 0 {
                Text(verbatim: "\(due)")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Color(hex: 0xFF3B30), in: Capsule())
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                    .offset(x: 6, y: -7)
                    .accessibilityLabel(L("今日の復習 \(due)語"))
            }
        }
        .frame(width: width, height: height)
    }

    @ViewBuilder private var cover: some View {
        if let path = book.coverPath {
            ZStack {
                Color(hex: BookCloth.value(for: book))
                StickerImage(path: path, url: dex?.url(for: path), contentMode: .fill, maxPoints: width)
                    .frame(width: width, height: height)
            }
        } else {
            ClothCover(book: book, width: width)
        }
    }

    /// The hinge: the cover bends into the spine a little in from its left edge.
    private var hinge: some View {
        HStack(spacing: 0) {
            Rectangle().fill(.black.opacity(0.26)).frame(width: max(1.5, width * 0.035))
            Rectangle().fill(.black.opacity(0.06)).frame(width: max(1, width * 0.02))
            Rectangle().fill(.white.opacity(0.14)).frame(width: max(1, width * 0.015))
        }
        .allowsHitTesting(false)
    }

    /// The edge of the pages, showing past the back cover.
    private var pages: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xF6F1E6)))
            var y: CGFloat = 1
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(Color(hex: 0xDCD3C2)))
                y += 2
            }
        }
        .frame(width: 3, height: height - 4)
        .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2))
        .shadow(color: .black.opacity(0.15), radius: 0.5, x: 1)
        .offset(x: 3, y: 1)
        .accessibilityHidden(true)
    }
}

/// A cover the app makes when there is no photo: cloth in the book's colour, the lesson's label, the title and the count.
struct ClothCover: View {
    let book: Book
    let width: CGFloat

    var body: some View {
        let v = BookCloth.value(for: book)
        let ink = BookCloth.ink(for: v)
        let parts = BookTitleParts.split(book.title)
        let em = max(8, width / 7.4)
        ZStack(alignment: .topLeading) {
            Color(hex: v)
            weave
            VStack(alignment: .leading, spacing: 0) {
                if let label = parts.label {
                    Text(label)
                        .font(.system(size: em * 0.62, weight: .bold))
                        .tracking(em * 0.1)
                        .opacity(0.75)
                        .lineLimit(1)
                }
                Text(parts.title)
                    .font(.system(size: em * 1.25, weight: .bold))
                    .lineSpacing(em * 0.1)
                    .lineLimit(width < 70 ? 3 : 4)
                    .minimumScaleFactor(0.6)
                    .padding(.top, parts.label == nil ? 0 : em * 0.35)
                Spacer(minLength: 0)
                Text(L("\(book.entries.count)語"))
                    .font(.system(size: em * 0.6, weight: .semibold).monospacedDigit())
                    .opacity(0.7)
                    .lineLimit(1)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, width * 0.11)
            .padding(.vertical, width * 4 / 3 * 0.09)
            .frame(width: width, height: width * 4 / 3, alignment: .topLeading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.title)
    }

    /// The cloth's weave, faint.
    private var weave: some View {
        Canvas { ctx, size in
            var y: CGFloat = 0
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.white.opacity(0.035)))
                y += 3
            }
            var x: CGFloat = 0
            while x < size.width {
                ctx.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(.black.opacity(0.04)))
                x += 3
            }
        }
        .allowsHitTesting(false)
    }
}

/// A book seen from its spine (背表紙): the cloth, two bands, the title running down it, the count at its foot.
struct BookSpineView: View {
    let book: Book
    let width: CGFloat
    let height: CGFloat
    var showsCount = true

    @Environment(DexStore.self) private var dex: DexStore?

    /// The spine's width on the shelf for a book of this height: a photographed spine keeps its own proportions (a
    /// thin one stands thin), but never thinner than a finger can find; a cloth spine, the width it is given.
    static func width(for book: Book, height: CGFloat, cloth: CGFloat) -> CGFloat {
        guard let path = book.spinePath, let aspect = SpineCrop.aspect(ofPath: path) else { return cloth }
        return min(64, max(16, (height * aspect).rounded()))
    }

    var body: some View {
        let v = BookCloth.value(for: book)
        ZStack {
            Color(hex: v)
            if let path = book.spinePath {
                // The learner's own spine, straightened when it was photographed.
                StickerImage(path: path, url: dex?.url(for: path), contentMode: .fill, maxPoints: height)
                    .frame(width: width, height: height)
                if showsCount {
                    Text("\(book.entries.count)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .frame(minHeight: 14)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 4)
                }
            } else {
                cloth(v)
            }
        }
        .frame(width: width, height: height)
        // The rounded spine: lighter on its left, darker on its right.
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.16)).frame(width: 2) }
        .overlay(alignment: .trailing) { Rectangle().fill(.black.opacity(0.18)).frame(width: 2) }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 2, bottomTrailingRadius: 2,
                                          topTrailingRadius: 3))
        .shadow(color: .black.opacity(0.25), radius: 2, x: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.title)
    }

    /// The cloth spine: two bands, the title running down it, the count at its foot.
    private func cloth(_ v: UInt32) -> some View {
        let ink = BookCloth.ink(for: v)
        let title = BookTitleParts.split(book.title)
        let text = (title.label.map { $0 + " " } ?? "") + title.title.components(separatedBy: CharacterSet(charactersIn: "，,。")).first!
        return ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(.white.opacity(0.35)).frame(height: 3).padding(.top, 12)
                spineTitle(text, ink: ink)
                    .padding(.top, 10)
                    .frame(maxHeight: .infinity, alignment: .top)
                if showsCount {
                    Text("\(book.entries.count)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(ink.opacity(0.8))
                        .padding(.bottom, 6)
                }
                Rectangle().fill(.white.opacity(0.35)).frame(height: 3).padding(.bottom, 10)
            }
        }
    }

    /// Han runs down the spine one character under another (縦書き); other titles are turned on their side.
    @ViewBuilder private func spineTitle(_ text: String, ink: Color) -> some View {
        let han = text.unicodeScalars.filter { $0.properties.isIdeographic }.count * 2 >= text.unicodeScalars.filter { !$0.properties.isWhitespace }.count
        let size = min(15, width * 0.42)
        if han {
            VStack(spacing: size * 0.08) {
                ForEach(Array(text.filter { !$0.isWhitespace }.prefix(max(1, Int((height - 70) / (size * 1.1)))).enumerated()),
                        id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.system(size: size, weight: .bold))
                        .foregroundStyle(ink)
                }
            }
        } else {
            Text(text)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .rotationEffect(.degrees(90))
                .frame(width: width, height: height - 70, alignment: .center)
        }
    }
}
