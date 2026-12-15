# AdMob（リワード広告）の ID と承認

## ID の置き場所

| 何 | どこ | 形 |
|---|---|---|
| アプリ ID | `ios/CatchWords-Info.plist` の `GADApplicationIdentifier` | `ca-app-pub-<16桁>~<10桁>` |
| リワード広告のユニット ID（本番） | `ios/CatchWords/Services/RewardedAds.swift` の `#else` 側の `unitID` | `ca-app-pub-<16桁>/<10桁>` |
| app-ads.txt | `scripts/build_site.py` が上のアプリ ID の 16 桁から作る → https://catchwords.app/app-ads.txt | `google.com, pub-<16桁>, DIRECT, f08c47fec0942fa0` |

- 16 桁は AdMob のアカウント（パブリッシャー ID）。アプリ ID とユニット ID の 16 桁が違うと、サイトの組み立て
  （`site.yml`）が止まる（2つのアカウントの ID が混ざるのを防ぐ）。
- DEBUG のビルドは Google の試験用ユニットのまま（自分の広告を押すのは規約違反）。
- アカウントを替える時に書き換えるのは上の2つだけ。app-ads.txt は main に入ると自動で新しい ID になる。

## 2026-12-14 の点検（「何回やっても承認されない」）

オーナーの画面（AdMob のホーム）: 「アプリは審査中です」と「お客様のアカウントは確認中です（通常 24 時間、最大 2 週間）」が
約 3 か月続き、審査をリクエストし直すと「不備があります」とだけ出る。理由のメールは来ない。

App Store 側（`ios-store-status.yml` を 2026-12-14 13:30 UTC に実行して読み直した）:

- **公開中は 1.0.7**（ビルド 1113、2026-11-28 提出）。広告（PR #2、2026-10-24 に main）は 1.0.4（2026-11-05 提出）
  から入っていて、1.0.4〜1.0.7 はどれも公開済み。
- **マーケティング URL・サポート URL は `https://catchwords.app`**、プライバシーポリシーも catchwords.app。
- catchwords.app は GitHub Pages で、app-ads.txt を含む組み立ては 2026-11-06 の main から公開済み（`site.yml` の deploy 成功）。
  この環境からは catchwords.app を開けないので、中身は端末のブラウザで確かめる。

→ **今の App Store は原因ではないと見られる。** ただし 11 月上旬に 1.0.4 が出るまでは、公開中の版の開発者のサイトが
`https://catchwords.lovable.app` だった（2026-10-21 に AdMob の「アプリの確認」が「app-ads.txt の詳細が AdMob アカウントの
情報と一致しません」と出したのはこのため。Lovable のプロジェクトは今は公開していない）。ストアの URL が替わった後は、
AdMob のアプリの app-ads.txt で「アップデートを確認」を押し直す必要がある。

（訂正: この節の最初の版は ci-previews に残っていた古い読み取りを見て「公開中は 1.0.3・URL は lovable.app」と書いたが、
誤りだった。ci-previews のコミットの日付はブランチを作り直した日で、中身の日付ではない。）

アカウント側（AdMob ヘルプ「Resolve common onboarding issues」answer/9905175、「About app readiness」answer/10564477）:

- 新しいアカウントの確認は通常 24 時間、まれに 2 週間。**アカウントの確認が済むまで、アプリは審査中のまま**になる。
- 確認が通らない原因として挙げられているのは、**重複したアカウント**（1人1つ。他のアカウントを閉じるまで新しい方は
  承認されない）、**お支払い情報などの設定の不足**、**ポリシーの問題**（ポリシー センター）。直す前に申請し直さない。
- app-ads.txt での「アプリの確認」は 2025 年 1 月から新しいアプリに必須で、確認の後にアプリの審査がある（answer/14538460）。

### 2026-12-15 オーナーの AdMob の画面で確かめたこと

- ホームの4つの項目: お支払い ✓（お支払いプロフィールの入力が完了）、広告ユニット ✓、アプリ「審査中」、
  アカウント「まだ承認されていません」。お支払いの本人確認は求められていない（収益が基準額に達した時だけ）。
- アプリの一覧: 承認状況「準備中」、ステータスの詳細「広告配信を制限しています（審査中）」、ストア App Store
  （6818121962）に紐づいている。アプリは**アカウントの承認待ち**で止まっている（About app readiness: 登録したばかりの
  アカウントのアプリは、アカウントの確認が済むまで「準備中」）。
- https://catchwords.app/app-ads.txt は端末で正しい1行が出る。AdMob の app-ads.txt の頁は「app-ads.txt を含む広告
  リクエストがありません」で表は空（広告リクエストが無いと出ない）。
- **広告リクエストは直近 7 日で 0**。アプリは、その日の無料の撮影が残り1回になった時だけ広告を読み込む
  （`CaptureView` → `RewardedAds.prepare()`）。本番の記録（開発者を除く、直近 40 日）では、撮影のあった日が 11 日分
  （9 人）、そのうち 1 日 4 回以上撮った日は 1 日だけ。広告の記録（`usage_events` の limit_hit・ad_*）はアプリが
  まだ送っていない。広告リクエストが無いことがアカウントの承認を止めるという公式の記述は見つからない。
- 理由のメール（件名 "Your application status"）は AdMob に登録した Google アカウントに届く。nori0122hiroshima の
  Gmail には AdMob・AdSense のメールが迷惑メール・ゴミ箱を含めて1通も無い → AdMob は別のメールで登録されている。

## アカウントを替える時の決まり（Google）

- **1人が持てる AdMob アカウントは1つ**。重複したアカウントは認められず、残す方を決めて他は解約する
  （AdMob ヘルプ「Account issues FAQ」answer/9686306）。新しく作る時は、AdMob に使ったことのないメールで登録する
  （「AdMob sign-up errors」answer/7356424）。古いアカウントを残したまま別のメールで作ると、重複として両方とも
  止められることがある。

## 替える手順

1. 古い AdMob アカウントを解約する（admob.google.com →「アカウント情報」の「アカウントのステータス」の横の解約。
   管理者だけができる。レポートは消えるので要る物は先に保存。AdMob を解約しても、同じ pub ID の AdSense
   （Web 版用、`monetization.adsensePublisherId`）は残る — AdMob ヘルプ answer/6273540）。
2. AdMob に使ったことのないメールで新しく登録する（名前・住所・支払いの情報は本人のもの）。
3. アプリを追加 →「App Store に公開されている」→ CatchWords を探して紐づける → リワード広告のユニットを1つ作る。
4. アプリ ID とユニット ID を Claude に渡す → 上の2か所を書き換え、TestFlight のビルドを作る。
   main に入ると catchwords.app の app-ads.txt も新しい pub ID になる。
5. 新しい ID の入った版を App Store に出す（公開中の版には古いアカウントの ID が入っている）。
6. AdMob → アプリ → app-ads.txt の「アップデートを確認」→ アプリの審査をリクエスト。確認には 24 時間ほどかかる。
