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

App Store Connect の読み取り（`ios-store-status.yml`、2026-12-12）で分かったこと:

- **App Store で公開中なのは 1.0.3**（2026-10-21 の提出が最後）。広告は 1.0.4（PR #2）から入ったので、公開中の
  アプリには AdMob が入っていない。1.0.4 は「提出準備中」のまま一度も審査に出ていない（今のビルドは 1.0.7）。
- **公開中の 1.0.3 のマーケティング URL・サポート URL は `https://catchwords.lovable.app`**。AdMob はストアに
  載っている開発者のサイトの app-ads.txt を読むので、catchwords.app の app-ads.txt は見られていない。Lovable の
  プロジェクトは「公開していない」状態。1.0.4 の記録には catchwords.app が入っているので、1.0.4 以降が公開されると直る。
  （マーケティング URL は版ごとの項目で、公開中の版では変えられない。）

→ AdMob のアカウントを替えても、この2つは変わらない。承認には**広告の入った版を App Store に出す**ことが要る。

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
5. 広告の入った版（1.0.4 以降、マーケティング URL は https://catchwords.app）を App Store の審査に出す。
6. 公開されたら AdMob → アプリ → app-ads.txt の「アップデートを確認」→ アプリの審査をリクエスト。
   app-ads.txt の確認には 24 時間ほどかかる。
