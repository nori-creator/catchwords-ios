import SwiftUI

/// 開発者の画面: 単語の絵（Pro）を作る AI の会社とモデル（owner 2026-11-29: 「とりあえず google の今のapiで進めて。あとから
/// chatgptなど必要があれば開発者の私は別のAIやモデルを変更できるようにして」）. Server `word-pictures.functions.ts`.
struct AdminWordPictureModelCard: View {
    private struct Config: Codable { var provider: String; var model: String }
    @State private var provider = "google"
    @State private var model = ""
    @State private var loaded = false
    @State private var saving = false
    @State private var notice: String?
    @State private var error: String?

    var body: some View {
        SettingsCard(title: L("単語の絵（Pro）")) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(L("会社"), selection: $provider) {
                    Text(verbatim: "Google").tag("google")
                    Text(verbatim: "OpenAI").tag("openai")
                }
                .pickerStyle(.segmented)
                TextField(provider == "google" ? "gemini-3.1-flash-image-preview" : "gpt-image-2", text: $model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scaledFont(size: 15)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border, lineWidth: 1))
                    .accessibilityIdentifier("adminAi.wordPicture.model")
                Text(L("すべての品詞の語に1枚ずつ。語ごとに1回作り、全員で使います。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        if saving { ProgressView().tint(.white) }
                        Text(L("保存")).scaledFont(size: 16, weight: .semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white)
                    .background(Theme.primary, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(saving || !loaded)
                .accessibilityIdentifier("adminAi.wordPicture.save")
                if let notice { Text(notice).scaledFont(size: 13).foregroundStyle(Theme.ok) }
                if let error { Text(error).scaledFont(size: 13).foregroundStyle(Theme.destructive) }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard !loaded else { return }
        if let c = try? await NativeAPI.call("adminGetWordPictureModel", [:], as: Config.self, timeout: 20) {
            provider = c.provider
            model = c.model
        }
        loaded = true
    }

    private func save() async {
        saving = true
        defer { saving = false }
        notice = nil
        error = nil
        let m = model.trimmingCharacters(in: .whitespaces)
        let fallback = provider == "google" ? "gemini-3.1-flash-image-preview" : "gpt-image-2"
        do {
            let c = try await NativeAPI.call("adminSetWordPictureModel", ["provider": provider, "model": m.isEmpty ? fallback : m],
                                             as: Config.self, timeout: 20)
            model = c.model
            notice = L("保存しました")
        } catch {
            self.error = error.localizedDescription
        }
    }
}
