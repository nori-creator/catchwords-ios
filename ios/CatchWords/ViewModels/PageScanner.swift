import AVFoundation
import SwiftUI
import UIKit

/// 連続スキャン in the camera's 文字 mode (owner 2026-12-06, 案 X, 「いつも連続」): watches the camera for a page
/// (`PageTracker`), outlines it on the viewfinder (`PageQuadView`, Core Animation — the frames never redraw SwiftUI), fills
/// the shutter's ring while the page is held still, and asks for the shot (`onShoot`) when it has been still for 0.6 s.
@Observable
final class PageScanner {
    enum Hint: Equatable {
        /// No page in view: 「頁をかざすと自動で撮ります」.
        case look
        /// A page held still: 「そのまま」.
        case hold
        /// The page in view was taken: 「撮りました。次の頁へ」.
        case taken
    }

    private(set) var hint: Hint = .look
    /// How long the page has been held still (0–1, in twentieths): the shutter's ring fills with it.
    private(set) var hold: Double = 0
    private(set) var isOn = false

    /// The outline on the viewfinder (set by `PageQuadOverlay`).
    @ObservationIgnored weak var overlay: PageQuadView?
    /// A page was held still: take it. Where it is on the viewfinder (in the overlay's points) is passed along.
    @ObservationIgnored var onShoot: ((CGRect?) -> Void)?
    /// The page's place on the viewfinder at the last frame (in the overlay's points).
    @ObservationIgnored private(set) var pageRect: CGRect?
    /// No shot while a page is being taken or the review is open.
    @ObservationIgnored var paused = false {
        didSet {
            guard paused != oldValue else { return }
            tracker?.setPaused(paused)
            #if DEBUG
            demoShot.paused = paused
            #endif
        }
    }

    @ObservationIgnored private var tracker: PageTracker?
    @ObservationIgnored private weak var camera: CameraService?
    @ObservationIgnored private var focusedAt: (point: CGPoint, time: Double)?
    /// The camera's point (0–1 of its frame) on the overlay.
    @ObservationIgnored private var toView: (CGPoint) -> CGPoint? = { _ in nil }

    /// Starts watching the live camera's frames (the back camera only: a page is read with the back camera).
    func start(camera: CameraService) {
        guard !isOn else { return }
        isOn = true
        self.camera = camera
        toView = { [weak camera] p in camera?.viewPoint(fromDevice: p) }
        let tracker = PageTracker { [weak self] update in
            Task { @MainActor in self?.apply(update) }
        }
        tracker.setPaused(paused)
        self.tracker = tracker
        camera.watchFrames(tracker, queue: tracker.queue)
        SoundService.shared.warmScanSounds()
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        camera?.watchFrames(nil, queue: nil)
        tracker = nil
        camera = nil
        #if DEBUG
        demoTask?.cancel()
        demoTask = nil
        #endif
        overlay?.show(nil, look: .hold(0))
        hint = .look
        hold = 0
        pageRect = nil
    }

    /// The learner pressed the shutter over a page: that page is not taken again by itself.
    func tookByHand() {
        tracker?.tookByHand()
        overlay?.flash()
        #if DEBUG
        if let f = demoLast { demoShot.tookByHand(f) }
        #endif
    }

    private func apply(_ u: PageTracker.Update) {
        guard isOn else { return }
        var shown: [CGPoint]?
        if let q = u.quad {
            let pts = q.corners.compactMap(toView)
            if pts.count == 4 { shown = pts }
        }
        if let shown {
            let xs = shown.map(\.x), ys = shown.map(\.y)
            pageRect = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0),
                              height: (ys.max() ?? 0) - (ys.min() ?? 0))
        }
        switch u.out {
        case .none:
            set(.look, 0)
            overlay?.show(nil, look: .hold(0))
        case .holding(let p):
            set(.hold, p)
            overlay?.show(shown, look: .hold(p))
            if let q = u.quad { focus(q) }
        case .taken:
            set(.taken, 0)
            overlay?.show(shown, look: .taken)
        case .shoot:
            set(.taken, 0)
            overlay?.show(shown, look: .taken)
            overlay?.flash()
            onShoot?(pageRect)
        }
    }

    private func set(_ h: Hint, _ p: Double) {
        if hint != h { hint = h }
        let q = (p * 20).rounded() / 20
        if hold != q { hold = q }
    }

    /// The camera keeps the page in focus: its middle, again when the page moved or after a while.
    private func focus(_ q: CoverCrop.Quad) {
        guard let camera else { return }
        let c = q.centre
        let now = CACurrentMediaTime()
        if let f = focusedAt, hypot(f.point.x - c.x, f.point.y - c.y) < 0.08, now - f.time < 2 { return }
        focusedAt = (c, now)
        camera.focusPage(at: c)
    }

    // MARK: The UI previews' camera (DEBUG)

    #if DEBUG
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    @ObservationIgnored private var demoShot = AutoShot()
    @ObservationIgnored private var demoLast: AutoShot.Frame?
    /// When the demo's pages started (the feed draws them from the same clock, `DemoScan`).
    @ObservationIgnored private(set) var demoStart: Double = 0

    /// The simulator has no camera: the demo's pages (`DemoScan`) are held under it one after another, and the same rule
    /// (`AutoShot`) decides when each is taken, from where the feed draws it.
    func startDemo() {
        guard !isOn else { return }
        isOn = true
        demoShot = AutoShot()
        demoShot.paused = paused
        demoStart = CACurrentMediaTime()
        toView = { [weak self] p in
            guard let b = self?.overlay?.bounds, b.width > 0 else { return nil }
            return CGPoint(x: p.x * b.width, y: p.y * b.height)
        }
        SoundService.shared.warmScanSounds()
        demoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let t = CACurrentMediaTime()
                let place = DemoScan.place(at: t - self.demoStart)
                let size = self.overlay?.bounds.size ?? .zero
                let quad = place.flatMap { DemoScan.quad($0, in: size) }
                let frame = AutoShot.Frame(time: t, quad: quad, sharpness: quad == nil ? 0 : 10,
                                           signature: place.map { DemoScan.signature($0.page) } ?? [])
                self.demoLast = frame
                let out = self.demoShot.feed(frame)
                self.apply(PageTracker.Update(quad: quad, out: out))
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }

    /// The demo page in view now (the shot takes its photo).
    var demoPage: Int? { DemoScan.place(at: CACurrentMediaTime() - demoStart)?.page }
    #endif
}

/// The outline of the page the camera sees, over the viewfinder: a thin white line with a blue glow round the page, a
/// light blue fill that deepens while the page is held still, a dot at each corner; it flashes white when the page is
/// taken and dims until the next page comes. All Core Animation, each frame's corners eased into the next (0.11 s).
final class PageQuadView: UIView {
    enum Look: Equatable {
        case hold(Double)
        case taken
    }

    private let fill = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let dots = CAShapeLayer()
    private let flashLayer = CAShapeLayer()
    private var visible = false
    private var lastPath: CGPath?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        let blue = UIColor(Theme.primaryBright)
        fill.fillColor = blue.withAlphaComponent(0.1).cgColor
        outline.fillColor = nil
        outline.strokeColor = UIColor.white.cgColor
        outline.lineWidth = 2.5
        outline.lineJoin = .round
        outline.shadowColor = blue.cgColor
        outline.shadowOpacity = 0.95
        outline.shadowRadius = 7
        outline.shadowOffset = .zero
        dots.fillColor = UIColor.white.cgColor
        dots.shadowColor = blue.cgColor
        dots.shadowOpacity = 0.9
        dots.shadowRadius = 5
        dots.shadowOffset = .zero
        flashLayer.fillColor = UIColor.white.cgColor
        flashLayer.opacity = 0
        for l in [fill, flashLayer, outline, dots] {
            l.opacity = 0
            layer.addSublayer(l)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ points: [CGPoint]?, look: Look) {
        guard let points, points.count == 4 else {
            guard visible else { return }
            visible = false
            fade(to: 0, duration: 0.22)
            return
        }
        let path = Self.outline(points)
        let corners = Self.corners(points)
        CATransaction.begin()
        if visible {
            CATransaction.setAnimationDuration(0.11)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        } else {
            CATransaction.setDisableActions(true)
        }
        fill.path = path
        outline.path = path
        flashLayer.path = path
        dots.path = corners
        CATransaction.commit()
        lastPath = path

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        switch look {
        case .hold(let p):
            outline.strokeColor = UIColor.white.cgColor
            outline.shadowOpacity = 0.95
            fill.fillColor = UIColor(Theme.primaryBright).withAlphaComponent(0.08 + 0.17 * min(1, max(0, p))).cgColor
            dots.fillColor = UIColor.white.cgColor
        case .taken:
            outline.strokeColor = UIColor.white.withAlphaComponent(0.4).cgColor
            outline.shadowOpacity = 0.2
            fill.fillColor = UIColor.clear.cgColor
            dots.fillColor = UIColor.white.withAlphaComponent(0.4).cgColor
        }
        CATransaction.commit()
        if !visible {
            visible = true
            fade(to: 1, duration: 0.18)
        }
    }

    /// The page was taken: a white flash over it (0 → 0.6 → 0 in 0.38 s).
    func flash() {
        guard lastPath != nil else { return }
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 0.6, 0]
        a.keyTimes = [0, 0.18, 1]
        a.duration = UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.38
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        flashLayer.add(a, forKey: "flash")
    }

    private func fade(to value: Float, duration: Double) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        for l in [fill, outline, dots] { l.opacity = value }
        CATransaction.commit()
    }

    /// The four corners joined, each corner rounded a little.
    private static func outline(_ p: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        let mid = CGPoint(x: (p[0].x + p[1].x) / 2, y: (p[0].y + p[1].y) / 2)
        path.move(to: mid)
        for i in 1...4 {
            let corner = p[i % 4]
            let next = p[(i + 1) % 4]
            path.addArc(tangent1End: corner, tangent2End: next, radius: 6)
        }
        path.closeSubpath()
        return path
    }

    private static func corners(_ p: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        for c in p { path.addEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)) }
        return path
    }
}

/// The outline's view over the viewfinder, handed to the scanner (which draws on it frame by frame).
struct PageQuadOverlay: UIViewRepresentable {
    let scanner: PageScanner

    func makeUIView(context: Context) -> PageQuadView {
        let v = PageQuadView(frame: .zero)
        scanner.overlay = v
        return v
    }

    func updateUIView(_ v: PageQuadView, context: Context) {
        if scanner.overlay !== v { scanner.overlay = v }
    }
}
