# 文字で撮る単語帳 ①〜④ を統合する時の手順

最終更新: 2026-11-29 ／ 対象: オーナーと、統合の作業をする AI

オーナーの決定（2026-11-29「またアプリに統合しないで、すべてできてから統合する」）: ①〜④ がそろい、オーナーが良いと
言うまで、**main に入れない・本番のデータベースを変えない・本番のサーバーに出さない**。この頁は、その時が来たら漏れなく
進めるための控え。ブランチは `claude/catchwords-app-evolution-w8z7t9`（PR #42、下書き）。

## 用語

| 言葉 | 意味 |
|---|---|
| main | 本番のアプリとサーバーの元になる枝。ここに入れると、サーバーは自動で本番に出る |
| 移行（migration） | データベースの形（表・列・決まり）を変える手順書。`supabase/migrations/` の SQL |
| TestFlight | App Store に出す前の試験版を、選んだ人の iPhone に配る Apple の仕組み |
| 表示言語の PR #75 | ドイツ語・フランス語・インドネシア語を足す変更（ブランチ `l10n/add-id-20261128-0634`、下書き） |

## 順番

1. **CI がすべて緑**（iOS check の組み立て・単体テスト・画面の写真、UI test、Server、contract、Site）。画面の写真を
   オーナーが見る（本棚・単語帳の頁・頁で解く復習・書く問題・文字のカメラ）。
2. **PR #75 と合わせる**（どちらを先に main に入れても、後の方で必ず次をする）
   - `ios/CatchWords/Resources/Localization/strings.json`: PR #75 は全部の行に de・fr・id を足し、このブランチは 167 行を
     足した。2つの表を**行ごとに合わせる**（キーの和、言語の和）。このブランチの 167 行には、統合の前に de・fr・id の訳を
     入れてある（`check_l10n.py` は `languages.json` にある言語だけを見るので、先に入れても壊れない）。
   - `de.lproj`・`fr.lproj`・`id.lproj` の `InfoPlist.strings` に、マイクと音声認識の2つの文を足す
     （`NSMicrophoneUsageDescription`・`NSSpeechRecognitionUsageDescription`。訳は下の「InfoPlist の訳」）。
   - サーバー: 頁を読む口（`page-words.functions.ts`）が意味を書く言語は、ほかの解説と同じ
     `explanationLanguageName`（PR #75 で de・fr・id を足した表）に従う。de・fr・id で意味が書かれるか、試験を1つ
     足して確かめる。
   - 合わせた後に `python3 scripts/check_l10n.py`・`check_server_text.py`・`check_native_contract.py`・サーバーの
     `npm test` を流す。
3. **本番のデータベースに移行を流す**: `supabase/migrations/20261129103430_books.sql`（単語帳 `books`・`book_entries`、
   `stickers.capture_type` に `scan`、字ごとの書く段 `writing_levels`、どれも足すだけ）。流す前に Supabase の
   バックアップの日時を確かめる。**2026-11-29 に流した**（案 B。`begin … rollback` で試してから。本番の版 `20261129103430`）。
4. **main に入れる** → サーバーが自動で本番に出る（`server.yml` は main で配備）。案 B で、このブランチのサーバーは
   2026-11-29 に先に本番へ出した（`server.yml` を手で動かした。native-fn の版 38 — 絵の指示を直して出し直した）。出した後の本番の記録: 500 番台なし（404 は出す前からあり、本番に無い発音の口を呼んだ物）。新しい口: `readPageWords`（流す口）・
   `addBookWords`・`listBooks`・`updateBook`・`deleteBook`・`removeBookWords`、`gradeReview` の `evidence`。
   数え方の変更: 順位・統計・分析は単語帳の語を数えない（`countsAsCollected`）。
5. **TestFlight**（`ios-release.yml` を手で動かす）→ オーナーの iPhone で、毎日の予習と復習に使えるかを確かめる
   （11-27 の合格の条件）。**2026-11-29 に 1.0.8 (1122) を送った**（このブランチ 4824da8。1.0.7 は審査を通って閉じたので
   1.0.8 — 発音の作業の試験版と同じ版で、ビルド番号で分ける）。配るのはオーナーだけ（App Store Connect の内部テストの
   グループで。「自動配信」がオンのグループに他の人がいれば外す）。
6. **プライバシーポリシー**: 下書き（`docs/legal/privacy-policy.*.md`・`site/src/privacy.*.html`）をオーナーが読み、
   「最終更新」の日付を公開の日にする。`site.yml` は main だけが catchwords.app に出す。
   App Store の「App のプライバシー」の答えは変わらない見込み（声は端末の外に出さない、頁の写真は送らない。
   書く段・単語帳は今までの「学習の記録」の中）— 公開の前に App Store Connect の答えと照らす。
7. **App Store の審査に出す時のメモ**: マイクと音声認識の許可は、単語帳の復習で「声に出して言う」問題を出す時だけ
   求める。聞き取りは端末の中だけ（`requiresOnDeviceRecognition`）。
8. **CLAUDE.md** の「①〜④ を作った時に Claude が決めたこと」を「統合した」に書き換える。

## 一緒に入ってしまう「しらべる」（オーナーの判断）

PR #42 には、11-08 に作った**しらべる**（ホームの右上の虫めがね、`HomeView` → `LookupSearchView`）も入っている。
オーナーは同じ日の夜に「今実装した調べるとか…一からやり直して」と言った。このまま統合すると古い版が利用者に出る。
決めること: (1) 統合の時は虫めがねを隠す（`DiaryFeature.enabled` と同じ形の旗。コードは消さない）、(2) そのまま出す、
(3) しらべるを作り直してから統合する。

## 統合の前にオーナーの iPhone で試す方法（オーナーの判断）

今のままでは、新しい機能はサーバーの関数と表が本番に無いので動かない。方法は3つ（費用は Supabase の公式の料金表、
2026-11-29 に確かめた: 試験用のデータベース（ブランチ）は Micro の大きさで 1時間 0.01344 ドル、月およそ 10 ドル、
使用量の上限の対象外）。

| 案 | 何をするか | 良い所 | 気をつける所 |
|---|---|---|---|
| A 試験用のデータベース | Supabase のブランチを作り、そこに移行と新しいサーバーを入れ、試験版のアプリをそこに向ける | 本番に何も触れない | 月およそ 10 ドル。AI の鍵などの設定をブランチにも入れる。今の図鑑の語は無い（新しいアカウント） |
| B 本番に「足すだけ」を先に入れる | 移行（足すだけ）とサーバーを先に本番へ。新しい画面のある試験版はオーナーだけに TestFlight で配る | 費用なし。自分の今の図鑑のまま試せる | 本番のサーバーが変わる（今のアプリには見えない口が増え、数え方の変更も出る）。オーナーの 11-29 の決定を変えることになる |
| C 今のまま | 全部そろって統合してから試す | 手間が無い | 実機で試すのが統合の後になる |

## InfoPlist の訳（PR #75 と合わせる時に de・fr・id の `InfoPlist.strings` へ足す）

```
de.lproj
"NSMicrophoneUsageDescription" = "CatchWords nutzt das Mikrofon bei der Wiederholung deiner Vokabelhefte, um zu prüfen, ob du ein Wort gesagt hast. Deine Stimme wird nur auf diesem iPhone erkannt und nie übertragen.";
"NSSpeechRecognitionUsageDescription" = "CatchWords nutzt die Spracherkennung bei der Wiederholung deiner Vokabelhefte, um die Wörter zu verstehen, die du sagst. Die Erkennung findet nur auf diesem iPhone statt, und deine Stimme wird nie übertragen.";

fr.lproj
"NSMicrophoneUsageDescription" = "CatchWords utilise le micro pendant les révisions de tes carnets pour vérifier si tu as bien dit le mot. Ta voix est reconnue uniquement sur cet iPhone et n’est jamais envoyée.";
"NSSpeechRecognitionUsageDescription" = "CatchWords utilise la reconnaissance vocale pendant les révisions de tes carnets pour entendre les mots que tu prononces. La reconnaissance se fait uniquement sur cet iPhone, et ta voix n’est jamais envoyée.";

id.lproj
"NSMicrophoneUsageDescription" = "CatchWords menggunakan mikrofon saat pengulangan buku kata untuk mengecek apakah kamu sudah mengucapkan katanya. Suaramu hanya dikenali di iPhone ini dan tidak pernah dikirim.";
"NSSpeechRecognitionUsageDescription" = "CatchWords menggunakan pengenalan ucapan saat pengulangan buku kata untuk mendengar kata yang kamu ucapkan. Pengenalan hanya dilakukan di iPhone ini, dan suaramu tidak pernah dikirim.";
```

訳の決め方（167 行）: 単語帳 = Vokabelheft / carnet / buku kata（どれも今の表の「単語帳」と同じ語）、聽寫 = Diktat /
dictée / dikte、段 = Stufe / Niveau / Tahap、しらべる = Nachschlagen / Rechercher / Cari kata。フランス語の「Niveau」は
TOCFL のレベルの訳とも同じ語なので、紛らわしければ「Étape」に替える。
