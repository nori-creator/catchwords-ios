import PhotosUI
import SwiftUI

/// 背表紙を撮る (owner 2026-12-06: 「背表紙もスキャンして、そのまま背表紙に…ただ背表紙は曲がったりすることがあるから読み込んで
/// ちゃんと修正してほしい」): the photo just taken or chosen, the spine found in it drawn with the scan's blue-white line, its
/// four corners and the middle of each long edge to move with a finger (a bowed spine: pull the middle onto its edge), an
/// arrow at its head, and the spine as it will stand on the shelf, straightened, at the bottom. A spine is thin on the
/// screen, so each point is held by a knob set a little out to its side (a line runs from the knob to the point), and a
/// magnified look shows the point while it is moved. 「上下を入れ替える」 turns the spine round; 「この背表紙にする」 sets it.
struct SpineCropView: View {
    let photo: UIImage
    /// The straightened spine (nil: cancelled).
    let onDone: (UIImage?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var upright: UIImage?
    @State private var shape: SpineCrop.Shape = SpineCrop.guess(aspect: 1)
    @State private var found = false
    @State private var ready = false
    @State private var drawn: CGFloat = 0
    @State private var dragging: Int?
    @State private var dragStart: CGPoint = .zero
    @State private var dragShape: SpineCrop.Shape?
    @State private var preview: UIImage?
    @State private var busy = false

    private var aspect: CGFloat {
        guard let s = upright?.size, s.height > 0 else { return 1 }
        return s.width / s.height
    }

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
            Text(L("背表紙を切り抜く"))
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
                .accessibilityIdentifier("spine.cancel")
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    @ViewBuilder
    private func stage(in area: CGSize) -> some View {
        if let upright {
            let fit = CoverCropView.fitRect(image: upright.size, in: area)
            ZStack(alignment: .topLeading) {
                Image(uiImage: upright)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    .waitBeam(!ready || busy, cornerRadius: 4)
                    .offset(x: fit.minX, y: fit.minY)
                    .accessibilityHidden(true)
                if ready {
                    SpineOutline(shape: shape, fit: fit, outside: area)
                        .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    glowLine(fit: fit)
                    headArrow(fit: fit)
                    ForEach(0..<6, id: \.self) { i in handle(i, fit: fit, area: area) }
                    if let i = dragging { loupe(i, fit: fit, image: upright, area: area) }
                }
            }
            .frame(width: area.width, height: area.height, alignment: .topLeading)
            .coordinateSpace(.named("spine.stage"))
        } else {
            Color.clear
                .frame(width: area.width, height: area.height)
                .overlay { ProgressView().tint(.white) }
        }
    }

    private func glowLine(fit: CGRect) -> some View {
        let line = SpineOutline(shape: shape, fit: fit, outside: nil).trim(from: 0, to: drawn)
        let round = StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
        return ZStack {
            line.stroke(ScanGlow.glowLine, style: round).blur(radius: 8).opacity(0.6).blendMode(.screen)
            line.stroke(ScanGlow.glowLine, style: round).blur(radius: 2.5).opacity(0.65).blendMode(.screen)
            line.stroke(LinearGradient(gradient: ScanGlow.core, startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .shadow(color: Color(red: 140 / 255, green: 200 / 255, blue: 1).opacity(0.95), radius: 5)
                .shadow(color: Color(red: 40 / 255, green: 120 / 255, blue: 1).opacity(0.6), radius: 16)
        }
        .allowsHitTesting(false)
    }

    /// The head of the spine: an arrow just past its top edge, pointing the way the spine will stand.
    private func headArrow(fit: CGRect) -> some View {
        let head = CoverCropView.point(SpineCrop.Shape.mid(shape.tl, shape.tr), in: fit)
        let foot = CoverCropView.point(SpineCrop.Shape.mid(shape.bl, shape.br), in: fit)
        let dx = head.x - foot.x, dy = head.y - foot.y
        let d = max(1, hypot(dx, dy))
        let angle = Angle(radians: atan2(dy, dx) + .pi / 2)
        return Image(systemName: "arrow.up")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 26, height: 26)
            .background(.white, in: Circle())
            .rotationEffect(angle)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .position(x: head.x + dx / d * 26, y: head.y + dy / d * 26)
            .opacity(drawn >= 1 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Where a point's knob sits: out to its side of the spine (left points to the left, right points to the right, as
    /// the spine stands), far enough that the knobs of a thin spine do not sit on each other.
    private func knob(_ i: Int, fit: CGRect) -> (point: CGPoint, knob: CGPoint) {
        let p = CoverCropView.point(shape[i], in: fit)
        let head = CoverCropView.point(SpineCrop.Shape.mid(shape.tl, shape.tr), in: fit)
        let foot = CoverCropView.point(SpineCrop.Shape.mid(shape.bl, shape.br), in: fit)
        let up = CGPoint(x: head.x - foot.x, y: head.y - foot.y)
        let n = max(1, hypot(up.x, up.y))
        // Left as the spine stands is a quarter turn from up (y grows downward).
        var out = CGPoint(x: up.y / n, y: -up.x / n)
        if [1, 2, 5].contains(i) { out = CGPoint(x: -out.x, y: -out.y) }
        let leftMid = CoverCropView.point(shape.ml, in: fit), rightMid = CoverCropView.point(shape.mr, in: fit)
        let half = hypot(leftMid.x - rightMid.x, leftMid.y - rightMid.y) / 2
        let reach = max(0, 28 - half)
        return (p, CGPoint(x: p.x + out.x * reach, y: p.y + out.y * reach))
    }

    private func handle(_ i: Int, fit: CGRect, area: CGSize) -> some View {
        let at = knob(i, fit: fit)
        let corner = i < 4
        let names = [L("背表紙の左上の角"), L("背表紙の右上の角"), L("背表紙の右下の角"), L("背表紙の左下の角"),
                     L("背表紙の左の辺の真ん中"), L("背表紙の右の辺の真ん中")]
        let size: CGFloat = corner ? (dragging == i ? 30 : 24) : (dragging == i ? 24 : 18)
        return ZStack {
            // The line from the knob to the point it holds.
            Path { p in
                p.move(to: at.point)
                p.addLine(to: at.knob)
            }
            .stroke(.white.opacity(0.85), lineWidth: 1.5)
            .allowsHitTesting(false)
            Circle()
                .fill(.white)
                .frame(width: 5, height: 5)
                .position(at.point)
                .allowsHitTesting(false)
            Circle()
                .fill(corner ? .white.opacity(dragging == i ? 0.35 : 0.12) : .white.opacity(dragging == i ? 0.9 : 0.75))
                .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("spine.stage"))
                        .onChanged { v in
                            if dragging != i {
                                dragging = i
                                dragStart = shape[i]
                                dragShape = shape
                                Haptics.selection()
                            }
                            let p = CGPoint(x: min(1, max(0, dragStart.x + v.translation.width / fit.width)),
                                            y: min(1, max(0, dragStart.y + v.translation.height / fit.height)))
                            var s = dragShape ?? shape
                            if corner { s.moveCorner(i, to: p) } else { s[i] = p }
                            shape = s
                        }
                        .onEnded { _ in
                            dragging = nil
                            dragShape = nil
                            Task { await makePreview() }
                        }
                )
                .position(at.knob)
                .accessibilityLabel(names[i])
                .accessibilityIdentifier("spine.point.\(i)")
        }
        .frame(width: area.width, height: area.height)
        .opacity(drawn >= 1 ? 1 : 0)
        .animation(.snappy(duration: 0.18), value: dragging)
    }

    private func loupe(_ i: Int, fit: CGRect, image: UIImage, area: CGSize) -> some View {
        let side: CGFloat = 110
        let zoom: CGFloat = 2.6
        let p = CoverCropView.point(shape[i], in: fit)
        let above = p.y - side * 0.5 - 56 > 0
        let center = CGPoint(x: min(max(side / 2, p.x), area.width - side / 2), y: above ? p.y - 84 : p.y + 84)
        let shifted = CGRect(x: side / 2 - (p.x - fit.minX) * zoom, y: side / 2 - (p.y - fit.minY) * zoom,
                             width: fit.width * zoom, height: fit.height * zoom)
        return ZStack {
            Image(uiImage: image)
                .resizable()
                .frame(width: shifted.width, height: shifted.height)
                .offset(x: shifted.minX, y: shifted.minY)
                .frame(width: side, height: side, alignment: .topLeading)
            SpineOutline(shape: shape, fit: shifted, outside: nil)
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

    private var usable: Bool { shape.isUsable(aspect: aspect) }

    private var bottom: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                // The spine as it will stand on the shelf.
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(0.1))
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 2, bottomTrailingRadius: 2,
                                                              topTrailingRadius: 3))
                            .shadow(color: .black.opacity(0.5), radius: 3, x: 2)
                            .transition(.opacity)
                    }
                }
                .frame(width: 44, height: 132)
                .animation(.easeInOut(duration: 0.25), value: preview == nil)
                .accessibilityHidden(true)
                Text(hint)
                    .scaledFont(size: 14, weight: .medium)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                Button { turn() } label: {
                    Label(L("上下を入れ替える"), systemImage: "arrow.up.arrow.down")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .disabled(!ready || busy)
                .accessibilityIdentifier("spine.turn")
                Button { use() } label: {
                    Text(L("この背表紙にする"))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.primary, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .disabled(!ready || busy || !usable)
                .opacity(usable ? 1 : 0.5)
                .accessibilityIdentifier("spine.use")
            }
            .disabled(upright == nil)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var hint: String {
        if !usable { return L("点が交差しています。四隅を背表紙の角に合わせてください。") }
        return found ? L("背表紙が曲がっている時は、辺の真ん中の点を背表紙の縁に合わせると、まっすぐに直ります。矢印が背表紙の上です。")
            : L("背表紙が見つかりませんでした。四隅を背表紙の角に、辺の真ん中の点を縁に合わせてください。矢印が背表紙の上です。")
    }

    // MARK: Work

    private func prepare() async {
        let source = photo
        let (image, found) = await Task.detached(priority: .userInitiated) { () -> (UIImage, SpineCrop.Shape?) in
            let up = CoverCrop.upright(source)
            return (up, SpineCrop.detect(up))
        }.value
        upright = image
        shape = found ?? SpineCrop.guess(aspect: image.size.width / max(1, image.size.height))
        self.found = found != nil
        withAnimation(.easeOut(duration: 0.25)) { ready = true }
        if reduceMotion {
            drawn = 1
        } else {
            withAnimation(.easeOut(duration: 0.7)) { drawn = 1 }
        }
        if self.found { Haptics.selection() }
        await makePreview()
    }

    private func makePreview() async {
        guard let upright, usable else { return }
        let s = shape
        let small = await Task.detached(priority: .userInitiated) { SpineCrop.straighten(upright, shape: s, maxSide: 400) }.value
        guard s == shape else { return }
        preview = small
    }

    private func turn() {
        Haptics.selection()
        withAnimation(.snappy(duration: 0.22)) { shape = shape.turned }
        Task { await makePreview() }
    }

    private func use() {
        guard let upright, usable, !busy else { return }
        busy = true
        let s = shape
        Task {
            let spine = await Task.detached(priority: .userInitiated) { SpineCrop.straighten(upright, shape: s) }.value
            busy = false
            Haptics.success()
            onDone(spine)
        }
    }
}

/// The spine's outline (its head, down its right edge, its foot, up its left edge — the edges curved through their
/// middles), or with `outside` the stage with the spine cut out of it (dimmed).
private struct SpineOutline: Shape {
    var shape: SpineCrop.Shape
    let fit: CGRect
    let outside: CGSize?

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if let outside { p.addRect(CGRect(origin: .zero, size: outside)) }
        let steps = 24
        p.move(to: CoverCropView.point(shape.tl, in: fit))
        for k in 0...steps { p.addLine(to: CoverCropView.point(shape.right(CGFloat(k) / CGFloat(steps)), in: fit)) }
        for k in stride(from: steps, through: 0, by: -1) {
            p.addLine(to: CoverCropView.point(shape.left(CGFloat(k) / CGFloat(steps)), in: fit))
        }
        p.closeSubpath()
        return p
    }
}

/// 背表紙を撮る・写真から選ぶ for a book, from wherever it is asked (the book's ⋯, the shelf's long press): the camera or
/// the photo library, then the spine lined up and straightened (`SpineCropView`), then set as the book's spine.
struct SpinePhotoFlow: ViewModifier {
    @Binding var request: Request?

    struct Request: Identifiable, Equatable {
        enum Source { case camera, library }
        let id = UUID()
        let bookId: String
        let source: Source
    }

    @Environment(BookStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var shooting: Request?
    @State private var picking = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var pickingFor: String?
    @State private var cropping: Box?

    private struct Box: Identifiable {
        let id = UUID()
        let bookId: String
        let image: UIImage
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, r in
                guard let r else { return }
                request = nil
                switch r.source {
                case .camera: shooting = r
                case .library:
                    pickingFor = r.bookId
                    picking = true
                }
            }
            .fullScreenCover(item: $shooting) { r in
                SpineShootFlow { spine in
                    shooting = nil
                    if let spine { set(spine, for: r.bookId) }
                }
            }
            .fullScreenCover(item: $cropping) { box in
                SpineCropView(photo: box.image) { spine in
                    cropping = nil
                    if let spine { set(spine, for: box.bookId) }
                }
            }
            .photosPicker(isPresented: $picking, selection: $pickedItem, matching: .images)
            .onChange(of: pickedItem) { _, item in
                guard let item, let bookId = pickingFor else { return }
                pickedItem = nil
                Task {
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let image = await ImageTools.downsampledInBackground(data, maxSide: 3000) else { return }
                    cropping = Box(bookId: bookId, image: image)
                }
            }
    }

    private func set(_ spine: UIImage, for bookId: String) {
        Task { if let m = await store.setSpine(bookId, photo: spine) { router.showNotice(m) } }
    }
}

extension View {
    func spinePhotoFlow(_ request: Binding<SpinePhotoFlow.Request?>) -> some View {
        modifier(SpinePhotoFlow(request: request))
    }
}

/// The camera for a spine, then the spine lined up in the photo just taken (`SpineCropView`), in one screen.
private struct SpineShootFlow: View {
    let onDone: (UIImage?) -> Void
    @State private var photo: UIImage?

    var body: some View {
        if let photo {
            SpineCropView(photo: photo, onDone: onDone)
        } else {
            SystemCameraPicker { image in
                if let image { photo = image } else { onDone(nil) }
            }
            .ignoresSafeArea()
        }
    }
}
