import SwiftUI

/// B 撮った頁で (owner 2026-11-29): the learner's own page, close up on the word asked. The words still to come in the
/// round are under paper; once answered, a blue-white line runs over the paper, the word shows again, and a right
/// answer draws a blue underline under it. Words learned before carry a fainter line. A word whose page is not on this
/// phone (another phone, a sign-out) is shown as the characters cut from it, under the same paper (`CropCard`).
struct BookQuizStage: View {
    let model: BookQuizModel
    let height: CGFloat

    @State private var image: UIImage?
    @State private var shownPage: String?

    private var item: BookQuizItem? { model.current }
    private var page: StoredPage? { item.flatMap { PageStore.shared.page(for: $0.word.stickerId) } }

    var body: some View {
        GeometryReader { g in
            ZStack {
                if let page, let image, shownPage == page.id {
                    PageCloseUp(page: page, image: image, model: model, size: CGSize(width: g.size.width, height: height))
                        .transition(.opacity)
                } else if page == nil, let item {
                    CropCard(item: item, answered: model.phase == .answered, correct: model.outcome?.correct ?? false)
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: height)
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .task(id: page?.id) {
            guard let page else { return }
            if shownPage != page.id {
                let img = await PageStore.shared.image(page)
                withAnimation(.easeInOut(duration: 0.3)) {
                    image = img
                    shownPage = img == nil ? nil : page.id
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The page, zoomed in on the word asked (2.15×, the word a little above the middle).
private struct PageCloseUp: View {
    let page: StoredPage
    let image: UIImage
    let model: BookQuizModel
    let size: CGSize

    private static let zoom: CGFloat = 2.15

    struct Placement {
        let page: CGSize
        let offset: CGSize
    }

    /// The page's size at the screen's width, and the shift that brings the word asked into view once zoomed.
    private var placement: Placement {
        let aspect: CGFloat = CGFloat(max(1, page.width)) / CGFloat(max(1, page.height))
        let w: CGFloat = size.width
        let h: CGFloat = w / aspect
        let fallback = CGRect(x: 0.5, y: 0.5, width: 0, height: 0)
        let box: CGRect = model.current.flatMap { page.word($0.word.stickerId)?.boxes.first } ?? fallback
        let z: CGFloat = Self.zoom
        let cx: CGFloat = box.midX * w * z
        let cy: CGFloat = box.midY * h * z
        let tx: CGFloat = min(0, max(size.width - w * z, size.width / 2 - cx))
        let ty: CGFloat = min(0, max(size.height - h * z, size.height * 0.46 - cy))
        return Placement(page: CGSize(width: w, height: h), offset: CGSize(width: tx, height: ty))
    }

    var body: some View {
        let p = placement
        ZStack(alignment: .topLeading) {
            Image(uiImage: image)
                .resizable()
                .frame(width: p.page.width, height: p.page.height)
            PaperMarks(page: page, model: model, size: p.page)
        }
        .frame(width: p.page.width, height: p.page.height, alignment: .topLeading)
        .scaleEffect(Self.zoom, anchor: .topLeading)
        .offset(p.offset)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: model.current?.id)
    }
}

/// The paper over the words still to come, and the underlines under the words known.
private struct PaperMarks: View {
    let page: StoredPage
    let model: BookQuizModel
    let size: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(marks) { m in
                mark(m)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    struct Mark: Identifiable {
        enum Kind { case paper, current, revealing, underline }
        let id: String
        let rect: CGRect
        let kind: Kind
    }

    private var marks: [Mark] {
        var out: [Mark] = []
        let index = model.index
        let currentId = model.current?.word.stickerId
        let answered = model.phase == .answered
        let correctNow = model.outcome?.correct ?? false
        var asked: [String: Bool] = [:]
        for r in model.results where asked[r.item.word.stickerId] == nil { asked[r.item.word.stickerId] = r.correct }
        let upcoming = Set(model.items.enumerated().filter { $0.offset > index }.map { $0.element.word.stickerId })
        for w in page.words {
            for (i, r) in w.boxes.enumerated() {
                let id = "\(w.stickerId)-\(i)"
                if w.stickerId == currentId {
                    if answered {
                        out.append(Mark(id: id + "-beam", rect: r, kind: .revealing))
                        if correctNow { out.append(Mark(id: id + "-ul", rect: r, kind: .underline)) }
                    } else if model.current?.kind != .tone {
                        out.append(Mark(id: id + "-paper", rect: r, kind: .current))
                    }
                } else if let ok = asked[w.stickerId], !upcoming.contains(w.stickerId) {
                    if ok { out.append(Mark(id: id + "-ul", rect: r, kind: .underline)) }
                } else if upcoming.contains(w.stickerId) {
                    out.append(Mark(id: id + "-paper", rect: r, kind: .paper))
                }
            }
        }
        return out
    }

    @ViewBuilder private func mark(_ m: Mark) -> some View {
        let x: CGFloat = m.rect.minX * size.width
        let y: CGFloat = m.rect.minY * size.height
        let w: CGFloat = m.rect.width * size.width
        let h: CGFloat = m.rect.height * size.height
        let corner: CGFloat = max(1, h * 0.14)
        let boxW: CGFloat = w + h * 0.12
        let boxH: CGFloat = h * 1.06
        let lineY: CGFloat = y + h + max(0.8, h * 0.08)
        switch m.kind {
        case .paper, .current:
            PaperPatch(corner: corner, current: m.kind == .current, line: max(0.4, h * 0.03))
                .frame(width: boxW, height: boxH)
                .position(x: x + w / 2, y: y + h / 2)
                .transition(.opacity)
        case .revealing:
            RevealBeam(height: h)
                .frame(width: boxW, height: boxH)
                .position(x: x + w / 2, y: y + h / 2)
        case .underline:
            UnderlineGrow(width: w * 0.92, thickness: max(0.6, h * 0.06))
                .position(x: x + w / 2, y: lineY)
        }
    }
}

/// A piece of paper over a word (outlined in blue when it is the word asked).
private struct PaperPatch: View {
    let corner: CGFloat
    let current: Bool
    let line: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        shape
            .fill(Color(hex: 0xEDE7D9))
            .overlay {
                shape.strokeBorder(current ? Theme.primaryBright : Color.black.opacity(0.08), lineWidth: current ? line : 0.3)
            }
    }
}

/// The paper lifted by a blue-white line running over it (the app's scan light), then gone.
private struct RevealBeam: View {
    let height: CGFloat
    @State private var run = false
    @Environment(\.appReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color(hex: 0xEDE7D9))
                    .opacity(run ? 0 : 1)
                Rectangle()
                    .fill(Color.white)
                    .frame(width: max(0.6, height * 0.05))
                    .shadow(color: Theme.primary.opacity(0.9), radius: height * 0.12)
                    .offset(x: run ? g.size.width : 0)
                    .opacity(run ? 0 : 1)
            }
        }
        .clipShape(.rect(cornerRadius: max(1, height * 0.14), style: .continuous))
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.45)) { run = true }
        }
        .allowsHitTesting(false)
    }
}

/// A blue underline drawn from the left.
private struct UnderlineGrow: View {
    let width: CGFloat
    let thickness: CGFloat
    @State private var drawn = false

    var body: some View {
        Capsule()
            .fill(Theme.primaryBright)
            .frame(width: width, height: thickness)
            .scaleEffect(x: drawn ? 1 : 0.01, y: 1, anchor: .leading)
            .onAppear {
                withAnimation(.easeOut(duration: 0.35).delay(0.3)) { drawn = true }
            }
    }
}

/// A word whose page is not on this phone: the characters cut from it, under the same paper until answered.
struct CropCard: View {
    let item: BookQuizItem
    let answered: Bool
    let correct: Bool

    @Environment(DexStore.self) private var dex

    var body: some View {
        let sticker = dex.current(item.word.stickerId)
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: 0xF4EFE3))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            if let path = sticker?.cutoutImageUrl {
                StickerImage(path: path, url: dex.url(for: path), contentMode: .fit, maxPoints: 260)
                    .padding(18)
            } else {
                Text(item.word.headword)
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(Color(hex: 0x1F1A14))
            }
            if !answered && item.kind != .tone {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(hex: 0xE6DECB))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.primaryBright, lineWidth: 1)
                    }
                    .padding(14)
                    .transition(.opacity)
            } else if answered {
                RevealBeam(height: 60).padding(14)
                if correct {
                    VStack {
                        Spacer()
                        UnderlineGrow(width: 120, thickness: 3).padding(.bottom, 10)
                    }
                }
            }
        }
        .aspectRatio(2.4, contentMode: .fit)
        .frame(maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.3), value: answered)
    }
}
