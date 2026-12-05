import SwiftUI

/// How the bookshelf is laid out (owner 2026-11-29: the shelf follows the video of a game collection's shelf — the
/// layout, the shelf's material and what each book shows are changed from a Liquid Glass panel; chosen: oak, covers in
/// three columns). Kept on this phone.
enum ShelfLayout: String, CaseIterable, Identifiable {
    case list, two, three, four, spines
    var id: String { rawValue }

    var label: String {
        switch self {
        case .list: L("一覧")
        case .two: L("2列")
        case .three: L("3列")
        case .four: L("4列")
        case .spines: L("背表紙")
        }
    }

    var columns: Int {
        switch self {
        case .two: 2
        case .four: 4
        default: 3
        }
    }

    var isGrid: Bool { self == .two || self == .three || self == .four }
}

enum ShelfMaterial: String, CaseIterable, Identifiable {
    case none, oak, walnut, black, concrete, glass
    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: L("なし")
        case .oak: L("オーク")
        case .walnut: L("ウォルナット")
        case .black: L("黒")
        case .concrete: L("コンクリート")
        case .glass: L("ガラス")
        }
    }

    /// The bundled texture (made for this app: `Resources/Shelf`).
    var textureName: String? {
        switch self {
        case .oak: "shelf_oak"
        case .walnut: "shelf_walnut"
        case .concrete: "shelf_concrete"
        default: nil
        }
    }

    /// Walnut and black are dark: the labels on them are light.
    var isDark: Bool { self == .walnut || self == .black }

    var background: Color {
        switch self {
        case .none: Theme.background
        case .oak: Color(hex: 0xC9A170)
        case .walnut: Color(hex: 0x4A2F1E)
        case .black: Color(hex: 0x0B0B0D)
        case .concrete: Color(hex: 0x9C9EA0)
        case .glass: Color(light: 0xE9EDF1, dark: 0x1A1D22)
        }
    }

    /// The labels' ink on this material.
    var ink: Color {
        switch self {
        case .none, .glass: Theme.foreground
        case .walnut, .black: Color(hex: 0xF2EDE6)
        default: Color(hex: 0x1C1712)
        }
    }

    var subInk: Color { ink.opacity(0.72) }

    /// The 聽寫 date's colour on this material.
    var examInk: Color { isDark ? Color(hex: 0xFF9F6B) : Color(hex: 0xD9541A) }
}

/// What each book shows under it (`ShelfPanel` › 表示).
struct ShelfDetails: Equatable {
    var title = true
    var count = true
    var progress = true
    var due = true
    var exam = true

    var raw: String {
        var on: [String] = []
        if title { on.append("title") }
        if count { on.append("count") }
        if progress { on.append("progress") }
        if due { on.append("due") }
        if exam { on.append("exam") }
        return on.joined(separator: ",")
    }

    init() {}

    init(raw: String) {
        let on = Set(raw.split(separator: ",").map(String.init))
        title = on.contains("title")
        count = on.contains("count")
        progress = on.contains("progress")
        due = on.contains("due")
        exam = on.contains("exam")
    }
}

/// The ready-made looks (`ShelfPanel` › おすすめ).
enum ShelfPreset: String, CaseIterable, Identifiable {
    case shelf, clean, spines
    var id: String { rawValue }

    var label: String {
        switch self {
        case .shelf: L("本棚")
        case .clean: L("すっきり")
        case .spines: L("背表紙")
        }
    }

    var caption: String {
        switch self {
        case .shelf: L("オーク・3列")
        case .clean: L("なし・2列")
        case .spines: L("ウォルナット・背表紙")
        }
    }

    var material: ShelfMaterial {
        switch self {
        case .shelf: .oak
        case .clean: .none
        case .spines: .walnut
        }
    }

    var layout: ShelfLayout {
        switch self {
        case .shelf: .three
        case .clean: .two
        case .spines: .spines
        }
    }

    var details: ShelfDetails {
        var d = ShelfDetails()
        if self == .clean {
            d.progress = false
            d.due = false
        }
        return d
    }
}

/// A bundled shelf texture, decoded once.
enum ShelfTexture {
    private static var cache: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
              let img = UIImage(contentsOfFile: url.path) else { return nil }
        cache[name] = img
        return img
    }
}

/// The wall behind the books: the material's colour, with its texture filling it. The texture is an overlay, so the
/// wall takes the size it is given (an image filling it would make it wider than the screen).
struct ShelfWall: View {
    let material: ShelfMaterial
    /// The shelf's own wall runs under the status bar and the tab bar; a swatch stays in its frame.
    var fullScreen = true

    var body: some View {
        material.background
            .overlay {
                if let name = material.textureName, let img = ShelfTexture.image(name) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .ignoresSafeArea(edges: fullScreen ? .all : [])
    }
}

/// The board a row of books stands on: its front edge, the top the books stand on, and the shadow it throws below.
struct ShelfBoard: View {
    let material: ShelfMaterial

    private var height: CGFloat {
        switch material {
        case .none: 1
        case .glass: 10
        default: 14
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            front
                .frame(height: height)
            if material != .none {
                // The top surface, seen from a little above: a lighter strip just over the front edge.
                top
                    .frame(height: 5)
                    .offset(y: -5)
                // The shadow under the board.
                LinearGradient(colors: [Color.black.opacity(shadowOpacity), Color.clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
                    .offset(y: height)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height, alignment: .top)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var front: some View {
        switch material {
        case .none:
            Rectangle().fill(Theme.foreground.opacity(0.12))
        case .glass:
            Rectangle().fill(.white.opacity(0.5))
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) { Rectangle().fill(.white).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Color(hex: 0x788CA0).opacity(0.35)).frame(height: 1) }
        case .black:
            Rectangle().fill(Color(hex: 0x19191C))
                .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.6)).frame(height: 1) }
        default:
            textured(base: woodBase, at: 0.4)
                .overlay(alignment: .top) { Rectangle().fill(edgeLight).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(edgeDark).frame(height: 1) }
        }
    }

    private var shadowOpacity: Double {
        if material.isDark { return 0.55 }
        return material == .glass ? 0.12 : 0.30
    }

    private var woodBase: UInt32 {
        switch material {
        case .walnut: 0x3B2416
        case .concrete: 0xB4B6B7
        default: 0xB98A55
        }
    }

    private var edgeLight: Color {
        material == .walnut ? Color(hex: 0xFFDCBE).opacity(0.22) : Color.white.opacity(0.45)
    }

    private var edgeDark: Color {
        material == .walnut ? Color.black.opacity(0.5) : Color(hex: 0x3C1E0A).opacity(0.3)
    }

    @ViewBuilder private var top: some View {
        switch material {
        case .glass:
            Rectangle().fill(.white.opacity(0.55)).overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.9)).frame(height: 1) }
        case .black:
            Rectangle().fill(Color(hex: 0x26262A))
        case .walnut:
            textured(base: 0x3B2416, at: 0.2).overlay(Color(hex: 0xFFDCBE).opacity(0.14))
        case .concrete:
            textured(base: 0xB4B6B7, at: 0.1).overlay(Color.white.opacity(0.3))
        default:
            textured(base: 0xB98A55, at: 0.2).overlay(Color(hex: 0xFFEED2).opacity(0.38))
        }
    }

    /// The material's texture, a band of it taken `at` its height.
    private func textured(base: UInt32, at: CGFloat) -> some View {
        Color(hex: base)
            .overlay {
                if let name = material.textureName, let img = ShelfTexture.image(name) {
                    GeometryReader { g in
                        let w = max(g.size.width, 1)
                        let h = w * img.size.height / max(img.size.width, 1)
                        Image(uiImage: img)
                            .resizable()
                            .frame(width: w, height: h)
                            .offset(y: -h * at)
                    }
                    .clipped()
                }
            }
    }
}

extension Color {
    /// `#RRGGBB` (a book's cloth colour as stored).
    init?(hexString: String?) {
        guard let s = hexString, s.count == 7, s.hasPrefix("#"), let v = UInt32(s.dropFirst(), radix: 16) else { return nil }
        self.init(hex: v)
    }
}
