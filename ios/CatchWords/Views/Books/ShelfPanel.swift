import SwiftUI

/// The shelf's Liquid Glass panel (owner 2026-11-29, after the video of a game collection's shelf): 並べ方 (list, 2–4
/// columns, spines), 棚 (the shelf's material), 表示 (what each book shows) and おすすめ (ready-made looks).
struct ShelfPanel: View {
    @Binding var layout: String
    @Binding var material: String
    @Binding var details: String
    @State private var tab: Tab = .layout

    enum Tab: Hashable { case layout, material, details, presets }

    var body: some View {
        VStack(spacing: 12) {
            Picker(L("表示を変える"), selection: $tab) {
                Text(L("並べ方")).tag(Tab.layout)
                Text(L("棚")).tag(Tab.material)
                Text(L("表示")).tag(Tab.details)
                Text(L("おすすめ")).tag(Tab.presets)
            }
            .pickerStyle(.segmented)
            Group {
                switch tab {
                case .layout: layouts
                case .material: materials
                case .details: detailRows
                case .presets: presets
                }
            }
            .frame(minHeight: 140, alignment: .top)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .glassCard(34)
        .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
        .environment(\.colorScheme, .light)
        .accessibilityIdentifier("shelf.panel.sheet")
    }

    private func set(_ apply: () -> Void) {
        Haptics.selection()
        SoundService.shared.settingChanged()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { apply() }
    }

    // MARK: 並べ方

    private var layouts: some View {
        HStack(spacing: 8) {
            ForEach(ShelfLayout.allCases) { l in
                let on = layout == l.rawValue
                Button { set { layout = l.rawValue } } label: {
                    VStack(spacing: 6) {
                        Image(systemName: Self.icon(l))
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(on ? .white : Color(hex: 0x3C3C43))
                            .frame(maxWidth: .infinity)
                            .frame(height: 64)
                            .background(on ? Theme.primary : Color(hex: 0x767680).opacity(0.1),
                                        in: .rect(cornerRadius: 18, style: .continuous))
                        Text(l.label)
                            .scaledFont(size: 11.5, weight: .semibold)
                            .foregroundStyle(on ? Theme.primary : Color(hex: 0x3C3C43))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("shelf.layout.\(l.rawValue)")
            }
        }
    }

    static func icon(_ l: ShelfLayout) -> String {
        switch l {
        case .list: "list.bullet.rectangle"
        case .two: "square.grid.2x2"
        case .three: "square.grid.3x3"
        case .four: "square.grid.4x3.fill"
        case .spines: "books.vertical"
        }
    }

    // MARK: 棚

    private var materials: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 10) {
            ForEach(ShelfMaterial.allCases) { m in
                let on = material == m.rawValue
                Button { set { material = m.rawValue } } label: {
                    VStack(spacing: 6) {
                        MaterialSwatch(material: m)
                            .frame(height: 50)
                            .clipShape(.rect(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(on ? Theme.primary : Color.black.opacity(0.15), lineWidth: on ? 2.5 : 0.5)
                            }
                        Text(m.label)
                            .scaledFont(size: 11.5, weight: .semibold)
                            .foregroundStyle(on ? Theme.primary : Color(hex: 0x3C3C43))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("shelf.material.\(m.rawValue)")
            }
        }
    }

    // MARK: 表示

    private var detailRows: some View {
        let d = ShelfDetails(raw: details)
        return VStack(spacing: 6) {
            row(L("題名"), "textformat", d.title) { v in var n = d; n.title = v; details = n.raw }
            row(L("語数"), "number", d.count) { v in var n = d; n.count = v; details = n.raw }
            row(L("覚えた割合"), "chart.pie", d.progress) { v in var n = d; n.progress = v; details = n.raw }
            row(L("今日の復習の数"), "arrow.clockwise", d.due) { v in var n = d; n.due = v; details = n.raw }
            row(L("聽寫の日"), "calendar", d.exam) { v in var n = d; n.exam = v; details = n.raw }
        }
    }

    private func row(_ title: String, _ icon: String, _ on: Bool, _ apply: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { v in set { apply(v) } })) {
            Label {
                Text(title).scaledFont(size: 14.5, weight: .semibold).foregroundStyle(Color(hex: 0x0B121A))
            } icon: {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Color(hex: 0x3C3C43))
            }
        }
        .tint(Color(hex: 0x34C759))
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
        .background(Color(hex: 0x767680).opacity(0.1), in: .rect(cornerRadius: 14, style: .continuous))
    }

    // MARK: おすすめ

    private var presets: some View {
        HStack(spacing: 8) {
            ForEach(ShelfPreset.allCases) { p in
                Button {
                    set {
                        material = p.material.rawValue
                        layout = p.layout.rawValue
                        details = p.details.raw
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        PresetPreview(preset: p).frame(height: 84)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.label).scaledFont(size: 12.5, weight: .bold).foregroundStyle(Color(hex: 0x0B121A))
                            Text(p.caption).scaledFont(size: 10.5, weight: .medium).foregroundStyle(Color(hex: 0x3C3C43).opacity(0.75))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: 0x767680).opacity(0.1))
                    .clipShape(.rect(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("shelf.preset.\(p.rawValue)")
            }
        }
    }
}

/// A material's swatch: its wall with one board across it.
private struct MaterialSwatch: View {
    let material: ShelfMaterial
    var body: some View {
        ZStack(alignment: .bottom) {
            ShelfWall(material: material, fullScreen: false)
            ShelfBoard(material: material)
                .padding(.bottom, 12)
        }
    }
}

/// A preset's little picture: three covers (or six spines) on its material.
private struct PresetPreview: View {
    let preset: ShelfPreset
    private static let cloth: [UInt32] = [0x2F5D50, 0x3E5C76, 0xA9432E, 0x284B86, 0xE6DFD1, 0x24282D]

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ShelfWall(material: preset.material, fullScreen: false)
            HStack(alignment: .bottom, spacing: preset == .spines ? 3 : 8) {
                if preset == .spines {
                    ForEach(0..<6, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: Self.cloth[i]))
                            .frame(width: 10, height: CGFloat(30 + (i * 7) % 14))
                    }
                } else {
                    ForEach(0..<3, id: \.self) { i in
                        UnevenRoundedRectangle(topLeadingRadius: 1, bottomLeadingRadius: 1, bottomTrailingRadius: 2, topTrailingRadius: 2)
                            .fill(Color(hex: Self.cloth[i]))
                            .frame(width: 18, height: 24)
                            .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                    }
                }
            }
            .padding(.leading, 14)
            .padding(.bottom, preset.material == .none ? 12 : 13)
            ShelfBoard(material: preset.material)
                .padding(.bottom, 8)
        }
        .clipped()
    }
}
