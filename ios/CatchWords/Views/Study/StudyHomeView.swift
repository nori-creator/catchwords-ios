import SwiftUI

/// The way into the learning mode while it is being built: a small round button beside the 復習 tab's 図鑑｜単語帳
/// switch, for the developer only (`StudyFeature`). The tab is not renamed 学習 until the owner says so.
struct StudyEntryButton: View {
    @State private var open = false

    var body: some View {
        if StudyFeature.enabled {
            Button {
                SoundService.shared.pon(open: true)
                Haptics.selection()
                open = true
            } label: {
                Image(systemName: "graduationcap.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
                    .frame(width: 40, height: 40)
                    .glassCard(20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("学習"))
            .accessibilityIdentifier("study.open")
            .fullScreenCover(isPresented: $open) { StudyHomeView() }
        }
    }
}

/// 学習: the grammar points by TOCFL level (the 設計図's road, Level 1 → 6). A row opens the point's lesson
/// (`GrammarPageView`), which ends in its pattern drill.
struct StudyHomeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var points: [GrammarPoint] = []
    @State private var openPoint: GrammarPoint?

    private var levels: [Int] { Array(Set(points.map(\.level))).sorted() }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if points.isEmpty {
                        Text(L("この表示言語の文法の解説は、まだありません。"))
                            .scaledFont(size: 15)
                            .foregroundStyle(Theme.muted)
                            .padding(.top, 40)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(levels, id: \.self) { level in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: "TOCFL \(level)")
                                .scaledFont(size: 13, weight: .bold)
                                .foregroundStyle(Theme.muted)
                                .padding(.leading, 4)
                            VStack(spacing: 10) {
                                ForEach(points.filter { $0.level == level }, id: \.id) { point in
                                    row(point)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { points = GrammarBook.points(lang: L10n.lang) }
        .fullScreenCover(item: $openPoint) { GrammarPageView(point: $0) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.surface2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("閉じる"))
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("文法"))
                    .scaledFont(size: 30, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Text(L("型を図で理解して、声に出して身につける"))
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.muted)
                Label(L("作っている途中・開発者だけに表示"), systemImage: "hammer.fill")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.inset))
                    .padding(.top, 6)
            }
        }
        .padding(.top, 8)
    }

    private func row(_ point: GrammarPoint) -> some View {
        Button {
            SoundService.shared.pon(open: true)
            Haptics.selection()
            openPoint = point
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    FormulaBlocks(parts: point.formula, size: 17, centered: false)
                    markedText(point.gist, size: 14.5, weight: .regular, color: Theme.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted.opacity(0.7))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(point.pattern)
    }
}
