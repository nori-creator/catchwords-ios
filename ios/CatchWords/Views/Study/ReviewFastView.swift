import SwiftUI

/// 復習・ファスト (owner 2026-12-05: 「正解は右・間違いは左へ自動で（Tinder のように）」; 第7版: the picture and the
/// reader's language → the Chinese chunk among four — never the word alone). A pile of cards: the top one asks, the next
/// waits behind it. A right answer sends the card off to the right at once; a wrong one shows the right chunk, says it,
/// and sends the card off to the left. The grade is the answer and its time (`ReviewGrade`). No speaker on the
/// reader's-language side; the Chinese chunks have one each (12-05: 「日本の選択肢に発音ボタンはいらない」).
struct ReviewFastView: View {
    @State var model: StudyReviewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var images: [String: UIImage] = [:]
    @State private var fly: CGFloat = 0
    @State private var leaving = false
    @State private var okCount = 0
    @State private var againCount = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.background.ignoresSafeArea()
                switch model.phase {
                case .loading:
                    StudyLoading()
                case .empty(let reason):
                    StudyEmpty(reason: reason) { dismiss() }
                case .finished:
                    ReviewSummary(model: model, again: { restart() }, close: { dismiss() })
                case .asking, .answered:
                    VStack(spacing: 0) {
                        top
                        pile(geo.size)
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                        tally
                            .padding(.top, 14)
                            .padding(.bottom, 10)
                    }
                }
            }
        }
        .task { await model.start() }
        .task(id: model.index) { await readPictures() }
        .onChange(of: model.answer) { before, answer in
            // Only when the answer is given (not when its next day arrives from the server).
            if before == nil, let answer { answered(answer) }
        }
        .onDisappear { SoundService.shared.stopSpeaking() }
    }

    // MARK: the top

    private var top: some View {
        VStack(spacing: 10) {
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
                VStack(spacing: 1) {
                    Text(L("復習・ファスト"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(verbatim: "\(min(model.index + 1, model.total)) / \(model.total)")
                        .scaledFont(size: 12, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Color.clear.frame(width: 32, height: 32)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.border)
                    Capsule().fill(Theme.primary)
                        .frame(width: model.total == 0 ? 0 : g.size.width * CGFloat(model.index) / CGFloat(model.total))
                }
            }
            .frame(height: 4)
            .animation(.easeOut(duration: 0.3), value: model.index)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: the pile

    private func pile(_ size: CGSize) -> some View {
        ZStack {
            if let next = model.upcoming {
                ReviewFastCard(question: next, image: images[next.stickerId], answer: nil, live: false) { _ in }
                    .scaleEffect(leaving ? 1 : 0.94, anchor: .bottom)
                    .offset(y: leaving ? 0 : 16)
                    .opacity(leaving ? 1 : 0.7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let q = model.current {
                ReviewFastCard(question: q, image: images[q.stickerId], answer: model.answer, live: true) { option in
                    SoundService.shared.play(.c6PickTick1, volume: 0.45)
                    model.choose(option)
                }
                .id(q.id)
                .offset(x: fly * size.width * 1.25, y: abs(fly) * 30)
                .rotationEffect(.degrees(Double(fly) * 14), anchor: .bottom)
                .overlay(alignment: .top) { stamp }
                .onTapGesture {
                    // After a wrong answer, a tap sends the card off without waiting.
                    if let a = model.answer, !a.correct, !leaving { send(right: false) }
                }
                .transition(.identity)
            }
        }
        .frame(maxWidth: 560, maxHeight: .infinity)
    }

    /// The stamp on the card as it leaves: OK (right) or もう一度 (left).
    @ViewBuilder
    private var stamp: some View {
        if let a = model.answer, leaving || a.correct {
            Text(a.correct ? L("OK") : L("もう一度"))
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(a.correct ? Theme.ok : Theme.destructive)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(a.correct ? Theme.ok : Theme.destructive, lineWidth: 3))
                .rotationEffect(.degrees(a.correct ? -10 : 10))
                .padding(.top, 22)
                .frame(maxWidth: .infinity, alignment: a.correct ? .leading : .trailing)
                .padding(.horizontal, 28)
                .opacity(abs(fly) > 0.02 || a.correct ? 1 : 0)
                .allowsHitTesting(false)
        }
    }

    /// The two counts under the pile: the cards sent left and right.
    private var tally: some View {
        HStack {
            Label(L("もう一度 \(againCount)"), systemImage: "arrow.uturn.left")
                .foregroundStyle(againCount > 0 ? Theme.destructive : Theme.muted)
            Spacer()
            Label(L("OK \(okCount)"), systemImage: "checkmark")
                .labelStyle(TrailingIconLabel())
                .foregroundStyle(okCount > 0 ? Theme.ok : Theme.muted)
        }
        .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
        .padding(.horizontal, 28)
    }

    // MARK: the flow

    private func answered(_ answer: StudyReviewModel.Answer) {
        if answer.correct {
            SoundService.shared.play(.c6Choose, volume: 0.5)
            Task {
                try? await Task.sleep(for: .milliseconds(380))
                send(right: true)
            }
        } else {
            let at = model.index
            Task {
                if let q = model.current { await SoundService.shared.speakAndWait(q.right) }
                try? await Task.sleep(for: .milliseconds(450))
                guard model.index == at, !leaving else { return }
                send(right: false)
            }
        }
    }

    private func send(right: Bool) {
        guard !leaving, model.phase == .answered else { return }
        leaving = true
        Haptics.selection()
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.4, 0, 0.9, 0.6, duration: 0.36)) {
            fly = right ? 1 : -1
        }
        if right { okCount += 1 } else { againCount += 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 360))
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                fly = 0
                leaving = false
                model.next()
            }
            model.startTiming()
        }
    }

    private func restart() {
        okCount = 0
        againCount = 0
        Task { await model.start() }
    }

    private func readPictures() async {
        for q in [model.current, model.upcoming].compactMap({ $0 }) where images[q.stickerId] == nil {
            guard let p = WordPictures.shared.picture(q.headword), p.panels == 1, let url = URL(string: p.url) else { continue }
            let key = p.path?.isEmpty == false ? p.path! : p.url
            // A 4コマ: its key panel (the 2×2 is too busy at this size).
            let read: UIImage? = p.isComic
                ? await ComicStory.shared.keyImage(p, headword: q.headword)
                : await ImageCache.shared.load(url: url, key: key, maxPixel: 1200)
            if let img = read { images[q.stickerId] = img }
        }
    }
}

/// One card: the picture (or the colour of its part of speech) with the chunk's meaning, and four Chinese chunks.
private struct ReviewFastCard: View {
    let question: ReviewQuestion
    let image: UIImage?
    let answer: StudyReviewModel.Answer?
    let live: Bool
    let choose: (ReviewQuestion.Option) -> Void

    var body: some View {
        VStack(spacing: 0) {
            head
            VStack(spacing: 10) {
                ForEach(question.options, id: \.self) { option in
                    row(option)
                }
            }
            .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
    }

    /// The prompt: the picture, darkened at the foot for the white text, or a plain colour.
    private var head: some View {
        ZStack(alignment: .bottomLeading) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 190)
                    .clipped()
                    .overlay(LinearGradient(colors: [.clear, .black.opacity(0.62)], startPoint: .center, endPoint: .bottom))
            } else {
                Color(uiColor: StudyGround.ground(for: nil))
                    .frame(height: 150)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("中国語で言うと？"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(.white.opacity(0.82))
                Text(question.ask)
                    .scaledFont(size: 27, weight: .heavy)
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ option: ReviewQuestion.Option) -> some View {
        let state = rowState(option)
        return HStack(spacing: 10) {
            Text(option.text)
                .scaledFont(size: 22, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .taiwanGlyphs()
                .frame(maxWidth: .infinity, alignment: .leading)
            if state == .right {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.ok)
            } else if state == .wrong {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.destructive)
            }
            SpeakerButton(text: option.text, size: 36)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: 58)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.fill))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(state.stroke, lineWidth: state == .plain ? 0 : 2))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            guard live, answer == nil else { return }
            choose(option)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .animation(.easeOut(duration: 0.2), value: answer)
    }

    private enum RowState {
        case plain, right, wrong, faded

        var fill: Color {
            switch self {
            case .plain: Theme.surface2
            case .right: Theme.ok.opacity(0.14)
            case .wrong: Theme.destructive.opacity(0.1)
            case .faded: Theme.surface2.opacity(0.5)
            }
        }

        var stroke: Color {
            switch self {
            case .right: Theme.ok
            case .wrong: Theme.destructive
            default: .clear
            }
        }
    }

    private func rowState(_ option: ReviewQuestion.Option) -> RowState {
        guard let answer else { return .plain }
        if option.right { return .right }
        if option.text == answer.chosen { return .wrong }
        return .faded
    }
}

/// A label with its icon after the title.
private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
    }
}

// MARK: - Shared by the two reviews

struct StudyLoading: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text(L("問題を用意しています"))
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StudyEmpty: View {
    let reason: String
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(Theme.primary)
            Text(reason)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
            Button(L("閉じる"), action: close)
                .font(.system(size: 17, weight: .semibold))
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The end of a round: how many were right, and each chunk asked with its next day.
struct ReviewSummary: View {
    let model: StudyReviewModel
    let again: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 60, weight: .semibold))
                        .foregroundStyle(Theme.ok)
                        .padding(.top, 40)
                    Text(L("復習が終わりました"))
                        .scaledFont(size: 26, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                    Text(L("\(model.results.count)問のうち\(model.correctCount)問 正解"))
                        .scaledFont(size: 16, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                    VStack(spacing: 0) {
                        ForEach(Array(model.results.enumerated()), id: \.offset) { i, r in
                            HStack(spacing: 12) {
                                Image(systemName: r.correct ? "checkmark.circle.fill" : "arrow.uturn.left.circle.fill")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(r.correct ? Theme.ok : Theme.destructive)
                                Text(r.question.chunk)
                                    .scaledFont(size: 18, weight: .semibold)
                                    .foregroundStyle(Theme.foreground)
                                    .taiwanGlyphs()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer()
                                Text(r.question.form.name)  // lang-ok: the app's own words (L)
                                    .scaledFont(size: 12, weight: .semibold)
                                    .foregroundStyle(Theme.muted)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            if i < model.results.count - 1 {
                                Divider().padding(.leading, 48)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 10) {
                Button(action: again) {
                    Text(L("もう一度"))
                        .scaledFont(size: 17, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Capsule().fill(Theme.primary))
                }
                .buttonStyle(.plain)
                Button(L("閉じる"), action: close)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(minHeight: 44)
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}
