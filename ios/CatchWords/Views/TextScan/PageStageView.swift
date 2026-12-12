import SwiftUI
import UIKit

/// The photo of 文字で撮る, under the words' list (owner 2026-12-06: 「写真を上の方を持って拡大すると真ん中しか拡大できなくて、
/// その後スライドして上の方に行くことになってる…角の方をスライドしたいのに、真ん中しかスライドできずに」「画像を拡大すると…
/// 下線が消える」).
///
/// It was a SwiftUI picture scaled about its middle: a pinch at a corner zoomed the middle, and the underlines, drawn at
/// their size divided by the zoom, came out thinner than a pixel and were rounded away. Now it is a scroll view, as the
/// Photos app's: a pinch zooms where the fingers are and follows them as they move, one finger moves a zoomed page to any
/// corner, and the marks are drawn by Core Animation (never rounded away), the same thickness on screen at any zoom.
struct PageStage: UIViewRepresentable {
    let photo: UIImage
    let page: PageText
    let marks: [UnderlineMarks.Mark]
    /// The characters being read as a word now (a breathing blue box round them).
    let looking: Range<Int>?
    /// Where this read stopped (「ここまで」 under that line), nil while reading or when the page is done.
    let stop: Int?
    /// The words are coming in: the band (帯) runs down the page with them.
    let reading: Bool
    /// After a read: the part of the page (its unit square) to zoom to, once per id (the words read, when they are small).
    let focus: FocusRequest?
    let handle: PageStageHandle
    /// Where the band is: the bottom of the line of the last word that came (the left edge of its column on a page
    /// written top to bottom), in the page's unit square; nil before the first word.
    var band: CGFloat? = nil
    /// The page is written top to bottom, right to left (the band runs from the right).
    var vertical: Bool = false
    /// A tap on the page: its unit square, and a finger's reach in its height.
    let onPress: (CGPoint, CGFloat) -> Void

    struct FocusRequest: Equatable {
        let id: Int
        let rect: CGRect
        let zoom: CGFloat
    }

    func makeUIView(context: Context) -> PageStageView {
        let v = PageStageView(photo: photo, page: page)
        handle.view = v
        return v
    }

    func updateUIView(_ v: PageStageView, context: Context) {
        handle.view = v
        v.onPress = onPress
        v.page = page
        v.marks = marks
        v.looking = looking
        v.vertical = vertical
        v.stop = stop
        v.band = band
        v.reading = reading
        v.focus = focus
    }
}

/// Asked by the screen round the photo: where it is looking (「囲んで調べる」 opens there) and whether the learner moved it.
final class PageStageHandle {
    weak var view: PageStageView?
    var visibleCentre: CGPoint { view?.unitCentre ?? CGPoint(x: 0.5, y: 0.5) }
    var zoomed: Bool { (view?.zoomScale ?? 1) > 1.01 }
}

final class PageStageView: UIScrollView, UIScrollViewDelegate {
    private let pageView = UIView()
    private let imageView = UIImageView()
    private let wordsOn = CAShapeLayer()
    private let wordsOff = CAShapeLayer()
    private let lookingBox = CAShapeLayer()
    private let stopLine = CAShapeLayer()
    private let stopLabel = UILabel()
    /// 帯 (owner 2026-12-06: 「アニメーションは帯で」): what has not been read yet lies under a light veil; a soft blue band
    /// with a bright line at its edge moves down the page as the words come (from the right, for a page written top to
    /// bottom), each new word's underline drawing out from its left with a flash over its characters.
    private let veil = CALayer()
    private let bandGlow = CAGradientLayer()
    private let bandLine = CALayer()
    /// Where the band is (the page's unit square, across for a vertical page), only ever forward during a read.
    private var bandAt: CGFloat = 0
    private var bandOn = false
    /// Underlines drawing out now (left out of the drawn lines until their pop has played).
    private var popping: Set<String> = []

    /// The page as read so far (empty until the phone has read it).
    var page: PageText {
        didSet { if page.text != oldValue.text || page.boxes.count != oldValue.boxes.count { redraw() } }
    }
    /// The page's size at zoom 1 (the frame's: the frame has the photo's shape).
    private var base: CGSize = .zero
    /// The learner pinched or moved the page: no zoom of ours after that.
    private(set) var handled = false
    private var zoomedFor: Int?

    var onPress: (CGPoint, CGFloat) -> Void = { _, _ in }
    var marks: [UnderlineMarks.Mark] = [] {
        didSet {
            guard marks.map(\.id) != oldValue.map(\.id) || marks.map(\.on) != oldValue.map(\.on) else { return }
            let old = Set(oldValue.map(\.id))
            let fresh = marks.filter { !old.contains($0.id) }
            // Only words that came while reading pop (not the whole list when the photo first shows).
            if reading, !oldValue.isEmpty || bandOn, fresh.count <= 3, !UIAccessibility.isReduceMotionEnabled {
                for m in fresh { pop(m) }
            }
            drawMarks()
        }
    }
    var vertical = false
    var band: CGFloat? {
        didSet { if band != oldValue { moveBand(animated: true) } }
    }
    var looking: Range<Int>? {
        didSet { if looking != oldValue { drawLooking() } }
    }
    var stop: Int? {
        didSet { if stop != oldValue { drawStop() } }
    }
    var reading = false {
        didSet { if reading != oldValue { readingChanged() } }
    }
    var focus: PageStage.FocusRequest? {
        didSet { if focus != oldValue { zoomToFocus(animated: true) } }
    }

    init(photo: UIImage, page: PageText) {
        self.page = page
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        decelerationRate = .fast
        bouncesZoom = true
        minimumZoomScale = 1
        maximumZoomScale = 5

        imageView.image = photo
        imageView.contentMode = .scaleToFill
        pageView.addSubview(imageView)
        addSubview(pageView)

        let blue = UIColor(Theme.primaryBright)
        wordsOn.fillColor = blue.cgColor
        wordsOff.fillColor = blue.withAlphaComponent(0.4).cgColor
        lookingBox.fillColor = blue.withAlphaComponent(0.22).cgColor
        lookingBox.strokeColor = blue.cgColor
        stopLine.fillColor = nil
        stopLine.strokeColor = UIColor(Theme.gold).cgColor
        veil.backgroundColor = UIColor(red: 0.02, green: 0.05, blue: 0.11, alpha: 0.34).cgColor
        veil.opacity = 0
        bandGlow.opacity = 0
        bandLine.backgroundColor = UIColor.white.cgColor
        bandLine.shadowColor = blue.cgColor
        bandLine.shadowOpacity = 1
        bandLine.shadowRadius = 6
        bandLine.shadowOffset = .zero
        bandLine.opacity = 0
        for layer in [veil, bandGlow, wordsOff, wordsOn, lookingBox, stopLine, bandLine] { pageView.layer.addSublayer(layer) }

        stopLabel.text = L("ここまで")
        stopLabel.font = .systemFont(ofSize: 10, weight: .bold)
        stopLabel.textColor = UIColor(Theme.toastInk)
        stopLabel.backgroundColor = UIColor(Theme.gold)
        stopLabel.textAlignment = .center
        stopLabel.layer.masksToBounds = true
        stopLabel.isHidden = true
        pageView.addSubview(stopLabel)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, bounds.size != base else { return }
        // First layout, or the frame changed: the page at the new size, zoomed out.
        base = bounds.size
        zoomScale = 1
        pageView.frame = CGRect(origin: .zero, size: base)
        imageView.frame = pageView.bounds
        contentSize = base
        redraw()
        readingChanged()
        if zoomedFor != nil { zoomedFor = nil }
        zoomToFocus(animated: false)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { pageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { redraw() }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { handled = true }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { handled = true }

    /// The point of the page (its unit square) in the middle of what shows.
    var unitCentre: CGPoint {
        let z = max(zoomScale, 0.01)
        guard base.width > 0, base.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: (contentOffset.x + bounds.width / 2) / z / base.width,
                       y: (contentOffset.y + bounds.height / 2) / z / base.height)
    }

    /// After a read, the words it found when they are small on the page (not once the learner zoomed it themselves).
    private func zoomToFocus(animated: Bool) {
        guard let focus, focus.id != zoomedFor, !handled, base.width > 0 else { return }
        zoomedFor = focus.id
        let z = min(maximumZoomScale, max(1, focus.zoom))
        let size = CGSize(width: base.width / z, height: base.height / z)
        let rect = CGRect(x: focus.rect.midX * base.width - size.width / 2, y: focus.rect.midY * base.height - size.height / 2,
                          width: size.width, height: size.height)
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.6, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                           options: [.allowUserInteraction]) { self.zoom(to: rect, animated: false) }
        } else {
            zoom(to: rect, animated: false)
        }
    }

    // MARK: Drawing

    private func redraw() {
        drawMarks()
        drawLooking()
        drawStop()
        moveBand(animated: false)
    }

    /// The words read, underlined just under their characters: the same thickness on screen at any zoom
    /// (`UnderlineMarks.metrics`).
    private func drawMarks() {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        let on = CGMutablePath(), off = CGMutablePath()
        for m in marks where !popping.contains(m.id) {
            let (thick, gap) = UnderlineMarks.metrics(characterHeight: m.rect.height * base.height * z)
            let r = CGRect(x: m.rect.minX * base.width, y: min(base.height - thick / z, m.rect.maxY * base.height + gap / z),
                           width: max(2, m.rect.width * base.width), height: thick / z)
            (m.on ? on : off).addRoundedRect(in: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2)
        }
        wordsOn.path = on
        wordsOff.path = off
    }

    private func drawLooking() {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        let path = CGMutablePath()
        if let r = looking {
            let pad = 2 / z
            for b in page.lineBoxes(at: r.lowerBound, length: r.count) {
                let rect = CGRect(x: b.minX * base.width - pad, y: b.minY * base.height - pad,
                                  width: b.width * base.width + pad * 2, height: b.height * base.height + pad * 2)
                path.addRoundedRect(in: rect, cornerWidth: 3 / z, cornerHeight: 3 / z)
            }
        }
        lookingBox.path = path
        lookingBox.lineWidth = 1.2 / z
        lookingBox.removeAnimation(forKey: "pulse")
        guard looking != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.4
        a.duration = 0.6
        a.autoreverses = true
        a.repeatCount = .infinity
        lookingBox.add(a, forKey: "pulse")
    }

    /// 「ここまで」: a dashed gold line under the line this read stopped at, its label at the right end.
    private func drawStop() {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        guard let n = stop, let r = page.lineBoxes(at: max(0, n - 1), length: 1).first else {
            stopLine.path = nil
            stopLabel.isHidden = true
            return
        }
        let y = min(base.height - 1 / z, r.maxY * base.height + 7 / z)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: y))
        path.addLine(to: CGPoint(x: base.width, y: y))
        stopLine.path = path
        stopLine.lineWidth = 1.5 / z
        stopLine.lineDashPattern = [NSNumber(value: Double(5 / z)), NSNumber(value: Double(4 / z))]
        let size = stopLabel.intrinsicContentSize
        let w = size.width + 12, h = size.height + 4
        stopLabel.isHidden = false
        stopLabel.transform = .identity
        stopLabel.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        stopLabel.layer.cornerRadius = h / 2
        stopLabel.transform = CGAffineTransform(scaleX: 1 / z, y: 1 / z)
        stopLabel.center = CGPoint(x: base.width - (w / 2 + 6) / z, y: y)
    }

    // MARK: The band (帯)

    /// A read starts: the band at the page's top (its right edge, written top to bottom) and all of it under the veil. A
    /// read ends: the band runs on to the end and fades — unless the read stopped part way (「ここまで」), when the veil
    /// stays over what is left.
    private func readingChanged() {
        guard base.width > 0 else { return }
        if reading {
            // From the last word that came (the photo shown again part way through a read), else the page's start.
            bandAt = band.map { min(1, max(0, $0)) } ?? (vertical ? 1 : 0)
            bandOn = true
            popping.removeAll()
            moveBand(animated: false)
            fade([veil, bandGlow, bandLine], to: 1, duration: 0.22)
            return
        }
        guard bandOn else { return }
        bandOn = false
        if UIAccessibility.isReduceMotionEnabled {
            fade([veil, bandGlow, bandLine], to: 0, duration: 0.2)
            return
        }
        if stop != nil {
            // Stopped part way: the band fades where it is, the rest of the page stays under a lighter veil.
            fade([bandGlow, bandLine], to: 0, duration: 0.38)
            fade([veil], to: 0.6, duration: 0.38)
        } else {
            bandAt = vertical ? 0 : 1
            moveBand(animated: true, duration: 0.38)
            fade([veil, bandGlow, bandLine], to: 0, duration: 0.42)
        }
    }

    /// The band to the last word's line (only forward), eased there so it glides from word to word.
    private func moveBand(animated: Bool, duration: Double = 0.32) {
        guard base.width > 0, base.height > 0 else { return }
        if animated, bandOn, let b = band {
            bandAt = vertical ? min(bandAt, max(0, b)) : max(bandAt, min(1, b))
        }
        let z = max(zoomScale, 0.01)
        let glow = 28 / z
        let blue = UIColor(Theme.primaryBright)
        CATransaction.begin()
        if animated, !UIAccessibility.isReduceMotionEnabled {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.32, 1))
        } else {
            CATransaction.setDisableActions(true)
        }
        if vertical {
            let x = bandAt * base.width
            bandLine.frame = CGRect(x: x - 1 / z, y: 0, width: 2 / z, height: base.height)
            bandGlow.frame = CGRect(x: x, y: 0, width: glow, height: base.height)
            bandGlow.startPoint = CGPoint(x: 0, y: 0.5)
            bandGlow.endPoint = CGPoint(x: 1, y: 0.5)
            bandGlow.colors = [blue.withAlphaComponent(0.32).cgColor, blue.withAlphaComponent(0).cgColor]
            veil.frame = CGRect(x: 0, y: 0, width: max(0, x), height: base.height)
        } else {
            let y = bandAt * base.height
            bandLine.frame = CGRect(x: 0, y: y - 1 / z, width: base.width, height: 2 / z)
            bandGlow.frame = CGRect(x: 0, y: y - glow, width: base.width, height: glow)
            bandGlow.startPoint = CGPoint(x: 0.5, y: 0)
            bandGlow.endPoint = CGPoint(x: 0.5, y: 1)
            bandGlow.colors = [blue.withAlphaComponent(0).cgColor, blue.withAlphaComponent(0.32).cgColor]
            veil.frame = CGRect(x: 0, y: y, width: base.width, height: max(0, base.height - y))
        }
        bandLine.shadowRadius = 6 / z
        CATransaction.commit()
    }

    private func fade(_ layers: [CALayer], to value: Float, duration: Double) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        for l in layers { l.opacity = value }
        CATransaction.commit()
    }

    /// A new word's underline draws out from its left (0.2 → 1.08 → 1, 0.26 s) while a light flash passes over its
    /// characters (0 → 0.55 → 0, 0.62 s); then it joins the other lines.
    private func pop(_ m: UnderlineMarks.Mark) {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        let (thick, gap) = UnderlineMarks.metrics(characterHeight: m.rect.height * base.height * z)
        let r = CGRect(x: m.rect.minX * base.width, y: min(base.height - thick / z, m.rect.maxY * base.height + gap / z),
                       width: max(2, m.rect.width * base.width), height: thick / z)
        let line = CAShapeLayer()
        line.anchorPoint = CGPoint(x: 0, y: 0.5)
        line.frame = r
        line.path = CGPath(roundedRect: CGRect(origin: .zero, size: r.size), cornerWidth: r.height / 2,
                           cornerHeight: r.height / 2, transform: nil)
        line.fillColor = (m.on ? wordsOn.fillColor : wordsOff.fillColor)
        let grow = CAKeyframeAnimation(keyPath: "transform.scale.x")
        grow.values = [0.2, 1.08, 1]
        grow.keyTimes = [0, 0.7, 1]
        grow.duration = 0.26
        grow.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        line.add(grow, forKey: "grow")
        pageView.layer.insertSublayer(line, above: wordsOn)

        let pad = 3 / z
        let box = CGRect(x: m.rect.minX * base.width - pad, y: m.rect.minY * base.height - pad,
                         width: m.rect.width * base.width + pad * 2, height: m.rect.height * base.height + pad * 2)
        let glow = CAShapeLayer()
        glow.path = CGPath(roundedRect: box, cornerWidth: 4 / z, cornerHeight: 4 / z, transform: nil)
        glow.fillColor = UIColor(Theme.primaryBright).withAlphaComponent(0.55).cgColor
        glow.opacity = 0
        let flash = CAKeyframeAnimation(keyPath: "opacity")
        flash.values = [0, 1, 0]
        flash.keyTimes = [0, 0.25, 1]
        flash.duration = 0.62
        glow.add(flash, forKey: "flash")
        pageView.layer.insertSublayer(glow, below: wordsOff)

        popping.insert(m.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            self?.popping.remove(m.id)
            self?.drawMarks()
            line.removeFromSuperlayer()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.64) { glow.removeFromSuperlayer() }
    }

    // MARK: The finger

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard base.width > 0, base.height > 0 else { return }
        let p = g.location(in: pageView)
        // A finger's reach: about 14 pt on screen, whatever the zoom.
        onPress(CGPoint(x: p.x / base.width, y: p.y / base.height), 14 / (base.height * max(zoomScale, 0.01)))
    }
}
