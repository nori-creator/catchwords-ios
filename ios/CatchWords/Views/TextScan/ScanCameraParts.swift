import SwiftUI
import UIKit

// 連続スキャン's parts on the camera (owner 2026-12-06, 案 X: 「今のカメラモードで実装して。いつも連続」). Each reads only
// what it shows from the scanner or the scan, so a frame's news (the page held, a word found) redraws that part alone,
// never the whole camera screen.

/// A page small (its `TextScanModel.thumb`; a light sheet until it is made).
struct PageThumb: View {
    let image: UIImage?

    var body: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Color(white: 0.88)
        }
    }
}

/// Over the top of the viewfinder, what the camera is doing: 「頁をかざすと自動で撮ります」, 「そのまま」 while a page is
/// held, 「撮りました。次の頁へ」 once it is taken.
struct ScanHintPill: View {
    let scanner: PageScanner

    var body: some View {
        let hint = scanner.hint
        HStack(spacing: 7) {
            Image(systemName: Self.icon(hint))
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
            Text(Self.text(hint))
                .scaledFont(size: 14, weight: .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(hint == .taken ? Color(hex: 0xFFD60A) : .white)
        .padding(.horizontal, 14)
        .frame(minHeight: 32)
        .background(.black.opacity(0.5), in: Capsule())
        .animation(.snappy(duration: 0.22), value: hint)
        .opacity(scanner.isOn ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: scanner.isOn)
        .allowsHitTesting(false)
        .accessibilityIdentifier("scan.hint")
    }

    static func text(_ h: PageScanner.Hint) -> String {
        switch h {
        case .look: L("頁をかざすと自動で撮ります")
        case .hold: L("そのまま")
        case .taken: L("撮りました。次の頁へ")
        }
    }

    private static func icon(_ h: PageScanner.Hint) -> String {
        switch h {
        case .look: "doc.text.viewfinder"
        case .hold: "viewfinder"
        case .taken: "checkmark"
        }
    }
}

/// Over the bottom of the viewfinder: the words found so far on every page taken, counting up as they come (a spinner
/// while a page is being read). Tapping it opens the review.
struct ScanFoundPill: View {
    let session: TextScanSession
    let action: () -> Void

    var body: some View {
        let reading = session.isReading
        Button(action: action) {
            HStack(spacing: 8) {
                if reading {
                    ProgressView().controlSize(.mini).tint(.white)
                } else {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
                }
                Text(L("見つけた言葉"))
                    .scaledFont(size: 14, weight: .semibold)
                Text(verbatim: "\(session.found)")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(session.found)))
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .opacity(0.75)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .frame(minHeight: 36)
            .background(Theme.primary.opacity(0.94), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .animation(.snappy(duration: 0.24), value: session.found)
        .animation(.easeOut(duration: 0.2), value: reading)
        .accessibilityIdentifier("scan.found")
    }
}

/// Where 写真 was while pages are taken: the last pages taken, stacked, and how many there are. Tapping it opens the
/// review. It gives a little bounce as each page lands on it (`bump`).
struct PagePile: View {
    let session: TextScanSession
    /// A page still flying here (not on the pile yet).
    let hidden: UUID?
    let bump: Int

    var body: some View {
        let pages = session.pages.filter { $0.id != hidden }
        let shown = Array(pages.suffix(3))
        VStack(spacing: 5) {
            ZStack {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, p in
                    let fromTop = shown.count - 1 - i
                    PageThumb(image: p.thumb)
                        .frame(width: 32, height: 42)
                        .clipShape(.rect(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(.white.opacity(0.92), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .rotationEffect(.degrees([0, -7, 6][min(2, fromTop)]))
                        .offset(x: CGFloat([0, -3, 3][min(2, fromTop)]))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: 44, height: 44)
            .overlay(alignment: .topTrailing) {
                Text(verbatim: "\(pages.count)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(pages.count)))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Theme.primaryBright, in: Capsule())
                    .offset(x: 9, y: -7)
            }
            .keyframeAnimator(initialValue: 1.0, trigger: bump) { content, s in
                content.scaleEffect(s)
            } keyframes: { _ in
                CubicKeyframe(1.14, duration: 0.1)
                SpringKeyframe(1.0, duration: 0.36, spring: .bouncy)
            }
            Text(L("撮った頁"))
                .scaledFont(size: 11, weight: .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .frame(width: 68)
        .animation(.snappy(duration: 0.25), value: pages.count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("撮った頁"))
        .accessibilityValue(Text(verbatim: "\(pages.count)"))
        .accessibilityIdentifier("scan.pile")
    }
}

/// Where 切替 was while pages are taken: 完了 opens the review (the words of every page, chosen and added in one go).
struct ScanDoneButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: "checkmark")
                    .font(.system(size: 19, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(Theme.primaryBright, in: .rect(cornerRadius: 13, style: .continuous))
                Text(L("完了"))
                    .scaledFont(size: 11, weight: .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .frame(width: 68)
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityIdentifier("scan.done")
    }
}

/// The shutter's ring filling while a page is held still (it is taken when the ring closes, 0.6 s).
struct ScanHoldRing: View {
    let scanner: PageScanner

    var body: some View {
        Circle()
            .trim(from: 0, to: scanner.hold)
            .stroke(Theme.primaryBright, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .frame(width: 74, height: 74)
            .shadow(color: Theme.primaryBright.opacity(0.8), radius: 4)
            .animation(.linear(duration: 0.1), value: scanner.hold)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A page just taken, on its way from where it was on the viewfinder to the pile.
struct FlyingPage: Identifiable {
    let id = UUID()
    /// The page in the scan (the pile leaves it out until it lands).
    var pageId: UUID?
    let image: UIImage
    /// Where the page was (the camera screen's coordinates).
    let from: CGRect
    /// The whole viewfinder, when `image` is the whole picture (only the page's part of it is shown).
    let whole: CGRect?
}

/// The page shrinking into the pile (0.5 s): it leaves the viewfinder where it was, turns a little and lands on top of
/// the pile, which bounces as it does (`onLanded`).
struct FlyingPageView: View {
    let page: FlyingPage
    /// The pile's place (its pages are 32 × 42 at the middle of its top 44 points).
    let to: CGRect
    let onLanded: () -> Void
    @State private var landed = false

    var body: some View {
        let from = page.from
        let scale = min(32 / max(1, from.width), 42 / max(1, from.height))
        ZStack(alignment: .topLeading) {
            if let whole = page.whole {
                Image(uiImage: page.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: whole.width, height: whole.height)
                    .clipped()
                    .offset(x: whole.minX - from.minX, y: whole.minY - from.minY)
            } else {
                Image(uiImage: page.image).resizable()
            }
        }
        .frame(width: from.width, height: from.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(.white, lineWidth: landed ? 1.5 / max(0.01, scale) : 2)
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
        .scaleEffect(landed ? scale : 1)
        .rotationEffect(.degrees(landed ? -4 : 0))
        .position(x: landed ? to.midX : from.midX, y: landed ? to.minY + 22 : from.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.timingCurve(0.34, 0, 0.22, 1, duration: 0.5)) {
                landed = true
            } completion: {
                onLanded()
            }
        }
    }
}
