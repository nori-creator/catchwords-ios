import SwiftUI

/// 設定 › 規約と表記 › 書き順のデータ: where the writing questions' strokes come from, as their licences ask (全字庫: the
/// source named; Make Me a Hanzi: the Arphic Public License shown in full).
struct StrokeCreditsView: View {
    @Environment(\.dismiss) private var dismiss

    private var arphic: String {
        guard let url = Bundle.main.url(forResource: "ARPHICPL", withExtension: "TXT"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L("書く問題の字の形と書き順は、次のデータから作っています。書き順は台湾の教育部の標準字體に合わせてあります。"))
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    source(title: L("書き順"),
                           body: "數位發展部，CNS11643中文標準交換碼全字庫網站，https://www.cns11643.gov.tw（政府資料開放授權條款－第1版）")  // l10n-ignore lang-ok: the source named as its licence asks
                    source(title: L("字の形"),
                           body: "Make Me a Hanzi (https://github.com/skishore/makemeahanzi), hanzi-writer-data — Arphic Public License")  // lang-ok: a project's name
                    Text(arphic)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .textSelection(.enabled)
                }
                .padding(20)
            }
            .background(Theme.background)
            .navigationTitle(L("書き順のデータ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("完了")) { dismiss() }
                }
            }
        }
    }

    private func source(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).scaledFont(size: 13, weight: .semibold).foregroundStyle(Theme.muted)
            Text(verbatim: body).scaledFont(size: 14).foregroundStyle(Theme.foreground).textSelection(.enabled)
        }
    }
}
