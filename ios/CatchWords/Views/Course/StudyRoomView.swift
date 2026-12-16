import SwiftUI

/// Where the developer's 学習 tab stands. Everything for the textbook lives here (owner 2026-12-10: 「MTC のものはすべて、
/// 学習モードのところに固めてほしい。すべての機能を統合してほしい」): the 図鑑 tab keeps only the things photographed, the
/// camera only takes things, and the shelf, the wordbooks' review and the pages' scan open from 学習.
enum StudyRoom: Equatable {
    case home
    /// The wordbooks on their shelf (it was the 図鑑 tab's 単語帳 side).
    case shelf
    /// The wordbooks' review and 聽寫 (it was the 復習 tab's 単語帳 side).
    case bookReview
}

/// The 学習 tab's page: its home, or the room opened from it (the tab bar stays under each).
struct StudyRoomView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        Group {
            switch router.studyRoom {
            case .home: StudyHomeView()
            case .shelf: BookShelfView(onBack: back)
            case .bookReview: BookReviewHome(onBack: back)
            }
        }
        .transition(.opacity)
    }

    private func back() {
        SoundService.shared.pon(open: false)
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.25)) { router.studyRoom = .home }
    }
}

extension AppRouter {
    /// 学習's 「文字で撮る」: the camera in 文字, its 「‹ 学習」 back to 学習.
    func scanPagesFromStudy() {
        textFromStudy = true
        cameraTextMode = true
        tab = .camera
    }

    /// Back to 学習 from the camera (its room, the home unless said).
    func backToStudy(_ room: StudyRoom = .home) {
        textFromStudy = false
        reviewStudy = true
        studyRoom = room
        tab = .review
    }

    /// A wordbook opened on the shelf: 学習's shelf for the developer, the 図鑑 tab's 単語帳 side for everyone else.
    func openBook(_ id: String) {
        openBookId = id
        if StudyFeature.enabled {
            backToStudy(.shelf)
        } else {
            dexBooks = true
            tab = .dex
        }
    }
}

/// 「‹ 学習」 at the top left of a room opened from 学習, in the glass of the switch it stands in for.
struct StudyBackPill: View {
    var title: String = L("学習")
    /// On the shelf's dark woods the glass is dark.
    var dark = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                Text(title)
                    .scaledFont(size: 15, weight: .semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(dark ? Color.white : Theme.foreground)
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .frame(minHeight: 40)
            .glassCard(20)
            .environment(\.colorScheme, dark ? .dark : .light)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("study.back")
    }
}
