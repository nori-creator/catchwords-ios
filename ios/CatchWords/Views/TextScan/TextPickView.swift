import SwiftUI
import UIKit

/// 「囲んで調べる」 (owner 2026-12-05: 「ユーザーが自分で調べたい単語を囲った時にうまく囲めないから…ちゃんとユーザーが
/// ちゃんと調べられるかどうかをもう一度検査して、またページの上とか下の方に端に寄るほど、ユーザーが囲む機能が使いにくい」).
///
/// What went wrong on the small photo: a printed character there is a few points high under a finger, a finger drawn
/// round a word moved the photo instead (one finger pans a zoomed photo), and a word near the page's top or bottom could
/// not be brought away from the photo's edge. Here the page fills the screen, opens zoomed so its characters are about
/// 30 pt high at the place the small photo was showing, and has room past its edges so its first and last lines can be
/// brought to the middle. **One finger draws** — round a word, or along or under it — and the characters taken light up
/// as the finger goes; **two fingers move and zoom**; a tap takes one character (the word it is part of). 「この言葉を
/// 調べる」 reads the characters as one word into the list, ticked, and the screen stays open for the next word.
struct TextPickView: View {
    let model: TextScanModel
    /// Where the small photo was looking (the page's unit square): the page opens there.
    let focus: CGPoint
    let onClose: () -> Void

    @State private var selection: Range<Int>?
    /// The last look-up's answer, for the characters it was for.
    @State private var result: (range: Range<Int>, answer: TextScanModel.LookUp)?
    @State private var panelHeight: CGFloat = 220

    /// `chosen` and `answer`: characters already chosen and their answer (the UI previews).
    init(model: TextScanModel, focus: CGPoint, chosen: Range<Int>? = nil, answer: TextScanModel.LookUp? = nil,
         onClose: @escaping () -> Void) {
        self.model = model
        self.focus = focus
        self.onClose = onClose
        _selection = State(initialValue: chosen)
        _result = State(initialValue: chosen.flatMap { r in answer.map { (r, $0) } })
    }

    /// The longest run that is read as one word (a set phrase is at most about this long).
    static let longest = 12

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                PagePickCanvas(photo: model.photo, page: model.page, marks: marks, selection: selection,
                               looking: model.looking != nil, focus: focus,
                               topRoom: geo.safeAreaInsets.top + 56, bottomRoom: panelHeight) { range in
                    selection = range
                }
                .ignoresSafeArea()
                .accessibilityLabel(L("調べたい言葉を指でなぞるか、丸で囲んでください"))
                topBar
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    panel(bottomInset: geo.safeAreaInsets.bottom)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                }
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var marks: [UnderlineMarks.Mark] {
        var out: [UnderlineMarks.Mark] = []
        for w in model.words {
            let on = model.picked.contains(w.headword)
            for (i, r) in model.page.lineBoxes(at: w.at, length: w.length).enumerated() {
                out.append(UnderlineMarks.Mark(id: "\(w.headword)-\(i)", rect: r, on: on))
            }
        }
        return out
    }

    // MARK: Top

    private var topBar: some View {
        ZStack {
            Text(L("囲んで調べる"))
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(.white)
            HStack {
                Spacer()
                Button(action: onClose) {
                    Text(L("完了"))
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .accessibilityIdentifier("textpick.done")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background {
            LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .padding(.bottom, -24)
                .ignoresSafeArea(edges: .top)
        }
    }

    // MARK: The panel under the page

    private var selectedText: String? {
        guard let r = selection else { return nil }
        let units = Array(model.page.text.utf16)
        guard r.lowerBound >= 0, r.upperBound <= units.count else { return nil }
        return String(decoding: units[r], as: UTF16.self)
    }

    private var tooLong: Bool { (selection?.count ?? 0) > Self.longest }

    /// The answer for the characters chosen now (none once others are chosen).
    private var answer: TextScanModel.LookUp? {
        guard let result, result.range == selection else { return nil }
        return result.answer
    }

    private func panel(bottomInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(Theme.muted.opacity(0.3)).frame(width: 36, height: 5).frame(maxWidth: .infinity)
            panelBody
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .animation(.easeOut(duration: 0.2), value: selection)
            lookButton
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, max(16, bottomInset + 8))
        .background(Theme.card, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
    }

    @ViewBuilder private var panelBody: some View {
        if let answer {
            switch answer {
            case .added(let w):
                found(w, already: false)
            case .already(let w):
                found(w, already: true)
            case .none:
                note(L("言葉が見つかりませんでした。囲み直してください"))
            case .limit:
                note(L("今日読める60語を読みました"))
            case .failed:
                note(L("読めませんでした。もう一度押してください"))
            }
        } else if let text = selectedText {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: text)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityIdentifier("textpick.selected")
                Text(tooLong ? L("長すぎます。言葉だけを囲んでください") : L("囲んだ字を、1つの言葉として調べます"))
                    .scaledFont(size: 13)
                    .foregroundStyle(tooLong ? Theme.destructive : Theme.muted)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("調べたい言葉を指でなぞるか、丸で囲んでください"))
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("2本の指で動かす・拡大できます"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    private func found(_ w: PageWord, already: Bool) -> some View {
        HStack(spacing: 12) {
            ZhuyinWordView(headword: w.headword, zhuyin: w.zhuyin, size: 26, pinyin: w.pinyin, language: "zh-TW")
            VStack(alignment: .leading, spacing: 3) {
                Text(ReaderLanguage.shown(w.meaning, source: w.headword))
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(2)
                Label(already ? L("もう一覧にあります") : L("一覧に入れました"), systemImage: "checkmark.circle.fill")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
            }
            Spacer(minLength: 4)
            Button {
                SoundService.shared.speak(w.headword)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primary)
                    .frame(width: 40, height: 40)
                    .background(Theme.inset, in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("発音"))
        }
        .accessibilityIdentifier("textpick.found")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(Theme.foreground)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var canLook: Bool {
        selection != nil && !tooLong && model.looking == nil && answer == nil && model.phase == .ready
    }

    private var lookButton: some View {
        Button {
            guard let r = selection else { return }
            Task {
                let got = await model.lookUp(r)
                result = (r, got)
            }
        } label: {
            HStack(spacing: 8) {
                if model.looking != nil { ProgressView().tint(.white) }
                Text(model.looking != nil ? L("調べています…") : L("この言葉を調べる"))
            }
            .scaledFont(size: 17, weight: .semibold)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(canLook || model.looking != nil ? Theme.primary : Theme.muted.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .waitBeam(model.looking != nil, cornerRadius: 16, darkSurface: true)
        }
        .disabled(!canLook)
        .accessibilityIdentifier("textpick.look")
    }
}

/// The page under the finger: a scroll view (two fingers move and zoom it) with the page's marks, the characters chosen
/// and the finger's line drawn by Core Animation over the photo.
struct PagePickCanvas: UIViewRepresentable {
    let photo: UIImage
    let page: PageText
    let marks: [UnderlineMarks.Mark]
    let selection: Range<Int>?
    let looking: Bool
    let focus: CGPoint
    let topRoom: CGFloat
    let bottomRoom: CGFloat
    let onSelect: (Range<Int>?) -> Void

    func makeUIView(context: Context) -> PagePickView {
        PagePickView(photo: photo, page: page, focus: focus)
    }

    func updateUIView(_ v: PagePickView, context: Context) {
        v.onSelect = onSelect
        v.rooms = (topRoom, bottomRoom)
        v.marks = marks
        v.selection = selection
        v.looking = looking
    }
}

/// The scroll view of 「囲んで調べる」. The page is laid out at the screen's width (zoom 1) and opened zoomed in; its
/// insets leave room past each edge (four tenths of the space between the top bar and the panel), so the first and the
/// last lines can be brought to the middle, away from the screen's edges.
final class PagePickView: UIScrollView, UIScrollViewDelegate {
    private let pageView = UIView()
    private let imageView = UIImageView()
    private let wordsOn = CAShapeLayer()
    private let wordsOff = CAShapeLayer()
    private let chosen = CAShapeLayer()
    /// The finger's line: a wide soft blue, a narrower light blue and a white-blue core (the scan's light, `ScanGlow`).
    private let lineOuter = CAShapeLayer()
    private let lineMiddle = CAShapeLayer()
    private let lineCore = CAShapeLayer()

    private let page: PageText
    private let aspect: CGFloat
    private var focus: CGPoint
    /// The page's size at zoom 1 (points).
    private var base: CGSize = .zero
    private var placed = false
    /// The finger's points (the page's own points, at zoom 1).
    private var stroke: [CGPoint] = []

    var onSelect: (Range<Int>?) -> Void = { _ in }
    var rooms: (top: CGFloat, bottom: CGFloat) = (0, 0) {
        didSet { if rooms != oldValue { setNeedsLayout() } }
    }
    var marks: [UnderlineMarks.Mark] = [] {
        didSet { if marks.map(\.id) != oldValue.map(\.id) || marks.map(\.on) != oldValue.map(\.on) { drawMarks() } }
    }
    var selection: Range<Int>? {
        didSet { if selection != oldValue { drawChosen() } }
    }
    var looking = false {
        didSet { if looking != oldValue { pulse() } }
    }

    init(photo: UIImage, page: PageText, focus: CGPoint) {
        self.page = page
        self.aspect = photo.size.width / max(1, photo.size.height)
        self.focus = focus
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        decelerationRate = .fast
        bouncesZoom = true
        maximumZoomScale = 8
        // Two fingers move the page; one finger draws.
        panGestureRecognizer.minimumNumberOfTouches = 2

        imageView.image = photo
        imageView.contentMode = .scaleToFill
        pageView.addSubview(imageView)
        addSubview(pageView)

        let blue = UIColor(Theme.primaryBright)
        wordsOn.fillColor = blue.cgColor
        wordsOff.fillColor = blue.withAlphaComponent(0.4).cgColor
        chosen.fillColor = blue.withAlphaComponent(0.24).cgColor
        chosen.strokeColor = blue.cgColor
        for (layer, color) in [(lineOuter, UIColor(red: 40 / 255, green: 120 / 255, blue: 1, alpha: 0.22)),
                               (lineMiddle, UIColor(red: 120 / 255, green: 190 / 255, blue: 1, alpha: 0.6)),
                               (lineCore, UIColor(red: 0xDF / 255, green: 0xEE / 255, blue: 1, alpha: 1))] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineCap = .round
            layer.lineJoin = .round
        }
        for layer in [wordsOff, wordsOn, chosen, lineOuter, lineMiddle, lineCore] { pageView.layer.addSublayer(layer) }

        // On the scroll view, not the page: a ring round a word at the page's edge goes past the page.
        let draw = UIPanGestureRecognizer(target: self, action: #selector(drawn(_:)))
        draw.maximumNumberOfTouches = 1
        addGestureRecognizer(draw)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let size = CGSize(width: bounds.width, height: bounds.width / max(aspect, 0.01))
        if size != base {
            // First layout, or the screen turned: the page at the new width, looking where it looked.
            let keep = placed ? unitCentre : focus
            let zoom = placed ? zoomScale : 0
            base = size
            zoomScale = 1
            pageView.frame = CGRect(origin: .zero, size: base)
            imageView.frame = pageView.bounds
            contentSize = base
            let visible = max(1, bounds.height - rooms.top - rooms.bottom)
            minimumZoomScale = min(1, visible / max(base.height, 1))
            // Opened with its characters about 30 pt high (a finger's width), within 1×–6×.
            let character = page.medianHeight * base.height
            let opening = min(6, max(1, 30 / max(character, 1)))
            zoomScale = placed ? min(maximumZoomScale, max(minimumZoomScale, zoom)) : opening
            placed = true
            updateInsets()
            centre(on: keep)
            redraw()
        } else {
            updateInsets()
        }
    }

    /// Room past each edge: centred when the page is smaller than the space, else four tenths of the space (so the
    /// first and the last lines can be brought to its middle), above the panel and under the top bar.
    private func updateInsets() {
        let cw = base.width * zoomScale, ch = base.height * zoomScale
        let visible = max(1, bounds.height - rooms.top - rooms.bottom)
        let h: CGFloat = cw < bounds.width ? (bounds.width - cw) / 2 : bounds.width * 0.25
        let v: CGFloat = ch < visible ? (visible - ch) / 2 : visible * 0.4
        let insets = UIEdgeInsets(top: rooms.top + v, left: h, bottom: rooms.bottom + v, right: h)
        if contentInset != insets { contentInset = insets }
    }

    /// The point of the page (its unit square) in the middle of the space between the top bar and the panel.
    private var unitCentre: CGPoint {
        let z = max(zoomScale, 0.01)
        let midY = rooms.top + (bounds.height - rooms.top - rooms.bottom) / 2
        let x = (contentOffset.x + bounds.width / 2) / z / max(base.width, 1)
        let y = (contentOffset.y + midY) / z / max(base.height, 1)
        return CGPoint(x: x, y: y)
    }

    private func centre(on u: CGPoint) {
        let z = zoomScale
        let midY = rooms.top + (bounds.height - rooms.top - rooms.bottom) / 2
        var x = u.x * base.width * z - bounds.width / 2
        var y = u.y * base.height * z - midY
        x = min(max(x, -contentInset.left), contentSize.width + contentInset.right - bounds.width)
        y = min(max(y, -contentInset.top), contentSize.height + contentInset.bottom - bounds.height)
        contentOffset = CGPoint(x: x, y: y)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { pageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateInsets()
        redraw()
    }

    // MARK: Drawing

    private func redraw() {
        drawMarks()
        drawChosen()
        drawLine()
    }

    /// The words of the list, underlined as on the small photo (`UnderlineMarks`): the same thickness on screen at any zoom.
    private func drawMarks() {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        let on = CGMutablePath(), off = CGMutablePath()
        for m in marks {
            let (thick, gap) = UnderlineMarks.metrics(characterHeight: m.rect.height * base.height * z)
            let r = CGRect(x: m.rect.minX * base.width, y: m.rect.maxY * base.height + gap / z,
                           width: max(2, m.rect.width * base.width), height: thick / z)
            (m.on ? on : off).addRoundedRect(in: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2)
        }
        wordsOn.path = on
        wordsOff.path = off
    }

    /// The characters chosen: a soft blue box round each line of them.
    private func drawChosen() {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        let path = CGMutablePath()
        if let r = selection {
            let pad = 3 / z
            for b in page.lineBoxes(at: r.lowerBound, length: r.count) {
                let rect = CGRect(x: b.minX * base.width - pad, y: b.minY * base.height - pad,
                                  width: b.width * base.width + pad * 2, height: b.height * base.height + pad * 2)
                path.addRoundedRect(in: rect, cornerWidth: 5 / z, cornerHeight: 5 / z)
            }
        }
        chosen.path = path
        chosen.lineWidth = 1.5 / z
    }

    private func drawLine() {
        let z = max(zoomScale, 0.01)
        let path = CGMutablePath()
        if let first = stroke.first {
            path.move(to: first)
            for p in stroke.dropFirst() { path.addLine(to: p) }
        }
        for (layer, width) in [(lineOuter, 12.0), (lineMiddle, 5.5), (lineCore, 2.2)] {
            layer.path = path
            layer.lineWidth = CGFloat(width) / z
        }
    }

    /// While the word is being read, the box round the characters breathes.
    private func pulse() {
        chosen.removeAnimation(forKey: "pulse")
        guard looking, !UIAccessibility.isReduceMotionEnabled else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.4
        a.duration = 0.6
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        chosen.add(a, forKey: "pulse")
    }

    // MARK: The finger

    private func unit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x / max(base.width, 1), y: p.y / max(base.height, 1))
    }

    @objc private func drawn(_ g: UIPanGestureRecognizer) {
        guard !looking else { return }
        let p = g.location(in: pageView)
        switch g.state {
        case .began:
            // The pan starts after the finger has moved a little: its first point is where the touch began.
            let t = g.translation(in: pageView)
            stroke = [CGPoint(x: p.x - t.x, y: p.y - t.y), p]
            lineFade(false)
            choose(final: false)
        case .changed:
            let z = max(zoomScale, 0.01)
            if let last = stroke.last, hypot(p.x - last.x, p.y - last.y) * z < 2 { return }
            stroke.append(p)
            drawLine()
            choose(final: false)
        case .ended:
            stroke.append(p)
            choose(final: true)
            lineFade(true)
        default:
            lineFade(true)
        }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard !looking, base.height > 0 else { return }
        let u = unit(g.location(in: pageView))
        let radius = 18 / (base.height * max(zoomScale, 0.01))
        let next = page.index(near: u, radius: radius, aspect: aspect).flatMap { i in page.isHan(at: i) ? i..<(i + 1) : nil }
        if next != nil { Haptics.selection() }
        selection = next
        onSelect(next)
    }

    /// The characters the finger has taken so far (light up as it goes; a tick each time they change).
    private func choose(final: Bool) {
        let next = page.selection(along: stroke.map(unit), aspect: aspect)
        if next != selection {
            if next != nil { Haptics.selection() }
            selection = next
            onSelect(next)
        } else if final {
            onSelect(next)
        }
    }

    /// The finger's line stays while it draws, then fades.
    private func lineFade(_ out: Bool) {
        drawLine()
        for layer in [lineOuter, lineMiddle, lineCore] {
            layer.removeAnimation(forKey: "fade")
            layer.opacity = 1
        }
        guard out else { return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.stroke.isEmpty else { return }
            self.drawLine()
        }
        for layer in [lineOuter, lineMiddle, lineCore] {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0
            a.duration = 0.35
            layer.opacity = 0
            layer.add(a, forKey: "fade")
        }
        CATransaction.commit()
        stroke = []
    }
}
