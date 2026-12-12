import SwiftUI

/// 表紙を切り抜く (owner 2026-11-30: 「単語帳の表紙を取ったらその画像が切り抜けるようにして、切り抜いてそれが表紙になるように
/// して」): the photo just taken or chosen, the cover found in it drawn with the scan's blue-white line, its four corners
/// to move with a finger (a magnified look under the finger while one is moved), and the cover as it will be, small, at
/// the bottom. 「この表紙にする」 straightens the cover out of the photo; 「元の写真のまま」 keeps the photo as it is.
struct CoverCropView: View {
    let photo: UIImage
    /// The cover (nil: cancelled).
    let onDone: (UIImage?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var upright: UIImage?
    @State private var quad: CoverCrop.Quad = .inset
    @State private var found = false
    @State private var ready = false
    /// The line's drawing in (0 → 1) once the corners are known.
    @State private var drawn: CGFloat = 0
    @State private var dragging: Int?
    @State private var dragStart: CGPoint = .zero
    @State private var preview: UIImage?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                stage(in: geo.size)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            bottom
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await prepare() }
    }

    // MARK: Parts

    private var topBar: some View {
        ZStack {
            Text(L("表紙を切り抜く"))
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(.white)
            HStack {
                Button { onDone(nil) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.14), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel(L("キャンセル"))
                .accessibilityIdentifier("cover.cancel")
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    @ViewBuilder
    private func stage(in area: CGSize) -> some View {
        if let upright {
            let fit = Self.fitRect(image: upright.size, in: area)
            ZStack(alignment: .topLeading) {
                Image(uiImage: upright)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    // The wait light round the photo while the cover is looked for and while it is cut.
                    .waitBeam(!ready || busy, cornerRadius: 4)
                    .offset(x: fit.minX, y: fit.minY)
                    .accessibilityHidden(true)
                if ready {
                    // Outside the cover, dimmed.
                    CoverQuadShape(quad: quad, fit: fit, outside: area)
                        .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    glowLine(fit: fit)
                    ForEach(0..<4, id: \.self) { i in handle(i, fit: fit) }
                    if let i = dragging { loupe(i, fit: fit, image: upright, area: area) }
                }
            }
            .frame(width: area.width, height: area.height, alignment: .topLeading)
            .coordinateSpace(.named("cover.stage"))
        } else {
            Color.clear
                .frame(width: area.width, height: area.height)
                .overlay { ProgressView().tint(.white) }
        }
    }

    /// The scan's blue-white line round the cover (`ScanGlow`'s colours), drawn in once when the corners are found.
    private func glowLine(fit: CGRect) -> some View {
        let shape = CoverQuadShape(quad: quad, fit: fit, outside: nil).trim(from: 0, to: drawn)
        let round = StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
        return ZStack {
            shape.stroke(ScanGlow.glowLine, style: round).blur(radius: 8).opacity(0.6).blendMode(.screen)
            shape.stroke(ScanGlow.glowLine, style: round).blur(radius: 2.5).opacity(0.65).blendMode(.screen)
            shape.stroke(LinearGradient(gradient: ScanGlow.core, startPoint: .topLeading, endPoint: .bottomTrailing),
                         style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .shadow(color: Color(red: 140 / 255, green: 200 / 255, blue: 1).opacity(0.95), radius: 5)
                .shadow(color: Color(red: 40 / 255, green: 120 / 255, blue: 1).opacity(0.6), radius: 16)
        }
        .allowsHitTesting(false)
    }

    /// A corner to move: a white ring on the line, 44 pt to touch.
    private func handle(_ i: Int, fit: CGRect) -> some View {
        let p = Self.point(quad[i], in: fit)
        let names = [L("表紙の左上の角"), L("表紙の右上の角"), L("表紙の右下の角"), L("表紙の左下の角")]
        return Circle()
            .fill(.white.opacity(dragging == i ? 0.35 : 0.12))
            .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
            .frame(width: dragging == i ? 30 : 24, height: dragging == i ? 30 : 24)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("cover.stage"))
                    .onChanged { v in
                        if dragging != i {
                            dragging = i
                            dragStart = quad[i]
                            Haptics.selection()
                        }
                        var q = quad
                        q[i] = CGPoint(x: min(1, max(0, dragStart.x + v.translation.width / fit.width)),
                                       y: min(1, max(0, dragStart.y + v.translation.height / fit.height)))
                        quad = q
                    }
                    .onEnded { _ in
                        dragging = nil
                        Task { await makePreview() }
                    }
            )
            .position(p)
            .opacity(drawn >= 1 ? 1 : 0)
            .animation(.snappy(duration: 0.18), value: dragging)
            .accessibilityLabel(names[i])
            .accessibilityIdentifier("cover.corner.\(i)")
    }

    /// While a corner is moved: the photo round it, twice as large, above the finger (the finger hides the corner).
    private func loupe(_ i: Int, fit: CGRect, image: UIImage, area: CGSize) -> some View {
        let side: CGFloat = 110
        let zoom: CGFloat = 2.2
        let p = Self.point(quad[i], in: fit)
        // Above the corner, or below it near the top.
        let above = p.y - side * 0.5 - 56 > 0
        let center = CGPoint(x: min(max(side / 2, p.x), area.width - side / 2), y: above ? p.y - 78 : p.y + 78)
        return ZStack {
            Image(uiImage: image)
                .resizable()
                .frame(width: fit.width * zoom, height: fit.height * zoom)
                .offset(x: side / 2 - (p.x - fit.minX) * zoom, y: side / 2 - (p.y - fit.minY) * zoom)
                .frame(width: side, height: side, alignment: .topLeading)
            CoverQuadShape(quad: quad, fit: CGRect(x: side / 2 - (p.x - fit.minX) * zoom, y: side / 2 - (p.y - fit.minY) * zoom,
                                                   width: fit.width * zoom, height: fit.height * zoom), outside: nil)
                .stroke(ScanGlow.glowLine, lineWidth: 2)
            Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 10, height: 10)
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 8)
        .position(center)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bottom: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                // The cover as it will stand on the shelf.
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.white.opacity(0.1))
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 54, height: 72)
                            .clipped()
                            .transition(.opacity)
                    }
                }
                .frame(width: 54, height: 72)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 5,
                                                  topTrailingRadius: 5, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                .animation(.easeInOut(duration: 0.25), value: preview == nil)
                .accessibilityHidden(true)
                Text(hint)
                    .scaledFont(size: 14, weight: .medium)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                Button { keepWhole() } label: {
                    Text(L("元の写真のまま"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .accessibilityIdentifier("cover.whole")
                Button { useCrop() } label: {
                    Text(L("この表紙にする"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .disabled(!ready || busy || !quad.isConvex)
                .opacity(quad.isConvex ? 1 : 0.5)
                .accessibilityIdentifier("cover.use")
            }
            .disabled(upright == nil)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var hint: String {
        if !quad.isConvex { return L("角が交差しています。四隅を表紙の角に合わせてください。") }
        return found ? L("角を動かして、表紙の四隅に合わせられます。") : L("表紙が見つかりませんでした。角を動かして、表紙の四隅に合わせてください。")
    }

    // MARK: Work

    private func prepare() async {
        let source = photo
        let (image, corners) = await Task.detached(priority: .userInitiated) { () -> (UIImage, CoverCrop.Quad?) in
            let up = CoverCrop.upright(source)
            return (up, CoverCrop.detect(up))
        }.value
        upright = image
        quad = corners ?? .inset
        found = corners != nil
        withAnimation(.easeOut(duration: 0.25)) { ready = true }
        if reduceMotion {
            drawn = 1
        } else {
            withAnimation(.easeOut(duration: 0.7)) { drawn = 1 }
        }
        if found { Haptics.selection() }
        await makePreview()
    }

    private func makePreview() async {
        guard let upright, quad.isConvex else { return }
        let q = quad
        let small = await Task.detached(priority: .userInitiated) { CoverCrop.crop(upright, quad: q, maxSide: 300) }.value
        // A newer drag's preview wins.
        guard q == quad else { return }
        preview = small
    }

    private func useCrop() {
        guard let upright, quad.isConvex, !busy else { return }
        busy = true
        let q = quad
        Task {
            let cover = await Task.detached(priority: .userInitiated) { CoverCrop.crop(upright, quad: q) }.value
            busy = false
            Haptics.success()
            onDone(cover ?? upright)
        }
    }

    private func keepWhole() {
        Haptics.selection()
        onDone(upright ?? photo)
    }

    // MARK: Geometry

    /// Where the photo sits in the stage (fitted, centred).
    static func fitRect(image: CGSize, in area: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, area.width > 0, area.height > 0 else { return .zero }
        let s = min(area.width / image.width, area.height / image.height)
        let size = CGSize(width: image.width * s, height: image.height * s)
        return CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func point(_ p: CGPoint, in fit: CGRect) -> CGPoint {
        CGPoint(x: fit.minX + p.x * fit.width, y: fit.minY + p.y * fit.height)
    }
}

/// The cover's outline (from its top left, round), or with `outside` the stage with the cover cut out of it (dimmed).
private struct CoverQuadShape: Shape {
    let quad: CoverCrop.Quad
    let fit: CGRect
    let outside: CGSize?

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if let outside { p.addRect(CGRect(origin: .zero, size: outside)) }
        let c = quad.corners.map { CoverCropView.point($0, in: fit) }
        p.move(to: c[0])
        for k in 1..<4 { p.addLine(to: c[k]) }
        p.closeSubpath()
        return p
    }
}
