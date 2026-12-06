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
    /// The blue-white line runs over the page while the words come.
    let reading: Bool
    /// After a read: the part of the page (its unit square) to zoom to, once per id (the words read, when they are small).
    let focus: FocusRequest?
    let handle: PageStageHandle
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
        v.stop = stop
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
    private let sweep = CALayer()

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
        didSet { if marks.map(\.id) != oldValue.map(\.id) || marks.map(\.on) != oldValue.map(\.on) { drawMarks() } }
    }
    var looking: Range<Int>? {
        didSet { if looking != oldValue { drawLooking() } }
    }
    var stop: Int? {
        didSet { if stop != oldValue { drawStop() } }
    }
    var reading = false {
        didSet { if reading != oldValue { runSweep() } }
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
        sweep.backgroundColor = UIColor.white.cgColor
        sweep.shadowColor = UIColor(Theme.primary).cgColor
        sweep.shadowOpacity = 0.9
        sweep.shadowRadius = 7
        sweep.shadowOffset = .zero
        sweep.isHidden = true
        for layer in [wordsOff, wordsOn, lookingBox, stopLine, sweep] { pageView.layer.addSublayer(layer) }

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
        sweep.frame = CGRect(x: 0, y: 0, width: 3, height: base.height)
        redraw()
        runSweep()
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
        sweep.bounds.size.width = 3 / max(zoomScale, 0.01)
    }

    /// The words read, underlined just under their characters: the same thickness on screen at any zoom
    /// (`UnderlineMarks.metrics`).
    private func drawMarks() {
        guard base.width > 0 else { return }
        let z = max(zoomScale, 0.01)
        let on = CGMutablePath(), off = CGMutablePath()
        for m in marks {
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

    /// The blue-white line, left to right over and over until the last word of this read has come (the Cibby video).
    private func runSweep() {
        sweep.removeAnimation(forKey: "sweep")
        let on = reading && !UIAccessibility.isReduceMotionEnabled && base.width > 0
        sweep.isHidden = !on
        guard on else { return }
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = 0
        a.toValue = base.width
        a.duration = 1.4
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.repeatCount = .infinity
        sweep.position = CGPoint(x: 0, y: base.height / 2)
        sweep.add(a, forKey: "sweep")
    }

    // MARK: The finger

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard base.width > 0, base.height > 0 else { return }
        let p = g.location(in: pageView)
        // A finger's reach: about 14 pt on screen, whatever the zoom.
        onPress(CGPoint(x: p.x / base.width, y: p.y / base.height), 14 / (base.height * max(zoomScale, 0.01)))
    }
}
