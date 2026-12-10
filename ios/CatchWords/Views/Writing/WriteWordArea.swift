import SwiftUI

/// A word written character by character (④): a chip per character (the one being written outlined, written ones with
/// their stars), the pad, 書き順を見る and もう一度. Each character at its own level (なぞる / 始点だけ / 何も無し), or
/// all of them from the sound alone in 聽寫. Stars after each character (owner 2026-11-29: 星3つで褒める).
struct WriteWordArea: View {
    let word: String
    let dictation: Bool
    let onFinished: (_ stars: [Int]) -> Void

    @State private var index = 0
    @State private var stars: [Int] = []
    @State private var strokes: CharStrokes?
    @State private var loaded = false
    @State private var demoToken = 0
    @State private var resetToken = 0
    @State private var checkToken = 0
    @State private var checked = false
    @State private var toast: Int?
    @Environment(\.writingPadSide) private var padSide

    private var chars: [Character] { Array(word) }
    private var current: Character? { chars.indices.contains(index) ? chars[index] : nil }
    private var level: WritingLevel {
        guard let current else { return .blank }
        return dictation ? .dictation : WritingLevels.level(current)
    }

    var body: some View {
        VStack(spacing: 12) {
            chips
            GeometryReader { g in
                let side = min(g.size.width, padSide)
                ZStack(alignment: .top) {
                    if let current, loaded {
                        WritingPad(character: current, level: level, strokes: strokes, size: side, demoToken: demoToken,
                                   resetToken: resetToken, checkToken: checkToken) { mistakes in
                            finish(StrokeMatch.stars(mistakes: mistakes))
                        }
                        .id("\(index)-\(current)")
                    } else {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(hex: 0xFBFAF6))
                            .frame(width: side, height: side)
                            .shadow(color: .black.opacity(0.1), radius: 14, y: 6)
                    }
                    if let toast { StarToast(stars: toast).padding(.top, 12).transition(.opacity) }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: padSide)
            tools
        }
        .task(id: index) { await load() }
    }

    // MARK: Parts

    private var chips: some View {
        HStack(spacing: 8) {
            Button { speak() } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primary)
                    .frame(width: 40, height: 40)
                    .background(Theme.inset, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("発音を聞く"))
            .accessibilityIdentifier("writing.listen")
            ForEach(Array(chars.enumerated()), id: \.offset) { i, ch in
                let written = stars.indices.contains(i)
                HStack(spacing: 5) {
                    Text(dictation && !written ? "\u{FF1F}" : String(ch))
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(i == index || written ? Theme.foreground : Theme.muted)
                        .taiwanGlyphs()
                    if written { StarRow(count: stars[i], size: 9) }
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 52, minHeight: 40)
                .background(i == index ? Theme.inset : Theme.surface2,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if i == index {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.primary, lineWidth: 1.5)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var tools: some View {
        if loaded && strokes == nil && current != nil {
            FreeCharCheck(checked: checked, onCheck: {
                checked = true
                checkToken += 1
            }, onMark: { ok in finish(ok ? 3 : 1) })
        } else {
            HStack(spacing: 10) {
                if !dictation && strokes != nil {
                    tool(L("書き順を見る"), "play.fill") { demoToken += 1 }
                        .accessibilityIdentifier("writing.order")
                }
                tool(L("もう一度"), "arrow.counterclockwise") { resetToken += 1 }
                    .accessibilityIdentifier("writing.redo")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Flow

    private func load() async {
        loaded = false
        checked = false
        guard let current else { return }
        strokes = await StrokeData.strokes(for: current)
        loaded = true
        if dictation && index == 0 { speak() }
    }

    private func speak() {
        SoundService.shared.speak(dictation ? word : current.map(String.init) ?? word)
    }

    private func finish(_ n: Int) {
        guard let current, stars.count == index else { return }
        stars.append(n)
        WritingLevels.record(current, stars: n)
        if n >= 2 { Haptics.success() }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { toast = n }
        SoundService.shared.speak(String(current))
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
            if index + 1 < chars.count {
                index += 1
            } else {
                onFinished(stars)
            }
        }
    }
}

/// Stars in a row (lit or dim).
struct StarRow: View {
    let count: Int
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "star.fill")
                    .font(.system(size: size))
                    .foregroundStyle(i < count ? Color(hex: 0xFFC53D) : Color.gray.opacity(0.4))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("星\(count)つ"))
    }
}

/// 完ぺき / できた / もう少し with the character's stars, over the pad.
private struct StarToast: View {
    let stars: Int
    var body: some View {
        HStack(spacing: 8) {
            StarRow(count: stars, size: 18)
            Text(stars == 3 ? L("完ぺき") : stars == 2 ? L("できた") : L("もう少し"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(hex: 0x0B121A).opacity(0.86), in: Capsule())
    }
}

extension EnvironmentValues {
    /// The writing pad's side (smaller on a short screen).
    @Entry var writingPadSide: CGFloat = 300
}
