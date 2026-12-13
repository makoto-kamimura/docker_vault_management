# 残タスク

LocalVault の残っている作業をまとめる。仕様は [docs/spec.md](../spec.md)（マイルストーンは §18、要確認事項は §19）、実装時の決定は [docs/spec-review.md](../spec-review.md)、構成の現状は [README の「現在の状態」](../../README.md#現在の状態) を参照する。

2026-12-13 に、コード・README・仕様・CI・GitHub の設定を突き合わせて洗い出した。

## 1. マイルストーン（仕様 §18）

| # | 状態 | 残っていること |
|---|---|---|
| M1 共通基盤 | 一部 | TypeScript の暗号コアとテストベクタ（`app/packages/crypto-vectors`）はある。Swift / Kotlin の暗号コアは M4 / M5 と一緒に作る |
| M2 サーバー | ほぼ完了 | 本番に近い環境での通し確認（下の 3 章） |
| M3 スマホ本体 | 一部 | 画面は開発用コア（`@localvault/vault-engine`）で動く。ネイティブ VaultCore（Swift / Kotlin）へ差し替える |
| M4 iOS 拡張 | 未着手 | 初期設定の案内画面だけ |
| M5 Android サービス | 未着手 | 初期設定の案内画面だけ |
| M6 PC 連携 | ほぼ完了 | 実ブラウザでの手動確認と、配布の準備（下の 3 章・4 章） |
| M7 復旧コード | 一部 | スマホの画面はある。ネイティブ VaultCore での通し確認 |
| M8 仕上げ | 未着手 | 通信先の検証、性能、アクセシビリティ、セキュリティ検査、外部の専門家によるレビュー（推奨） |

## 2. ネイティブの段階（M3〜M5 の残り）

`app/mobile/app.config.ts` と `app/mobile/src/native/privacy.ts` に `TODO(native wave)` として残っているもの。

- [ ] ネイティブ VaultCore（Swift / Kotlin）を作り、開発用コアから差し替える。暗号の結果がテストベクタと一致することを確かめる
- [ ] `src/native/privacy.ts` の画面保護を、ネイティブのモジュールに渡す
- [ ] iOS：`appleTeamId`、entitlements（オートフィルの資格情報の提供・App Groups など）、`@bacons/apple-targets` による拡張のターゲット、`./plugins/with-ios-privacy-cover`
- [ ] Android：アプリ名（`strings.xml` の `app_name`）、`./plugins/with-network-security-config`、FCM の `googleServicesFile`
- [ ] 共通：`./plugins/with-psl`（Public Suffix List をネイティブに同梱する）
- [ ] M4 iOS のオートフィル拡張（候補表示、一覧、テキスト挿入、Identity Store の同期、有効化の誘導。AC-01〜03）
- [ ] M5 Android の AutofillService（入力欄の検出、照合、認証付き候補、検索、関連付け、インライン候補。AC-04〜06）

## 3. 動作確認（手作業）

- [ ] サーバー：本番に近い環境での通し確認（初回デプロイの手順は [runbook](../runbook.md#2-初回デプロイ)）
- [ ] ブラウザ拡張：実ブラウザ（Chromium 系）で、ペアリング → 解錠リクエスト → スマホでの承認 → 候補の表示と入力、を通す
- [ ] スマホ：実機で、初期設定 → ロック解除 → 項目の追加 → PC の承認 → 復旧コードの発行と復元、を通す（ネイティブの段階のあと）

## 4. 配布の準備

- [ ] 仕様 §19 の Q7（配布方法）と Q8（アプリ名・バンドル ID・Apple の Team ID・Firebase のプロジェクト）を決める。今は仮の値（`com.example.localvault` など）
- [ ] ブラウザ拡張の配布（Chrome ウェブストアの限定公開など。Q7 しだい）
- [ ] スマホのアプリの署名とストアへの提出（Q7 しだい）

## 5. 品質と運用

- [ ] **CI を入れる**：lint・依存の点検（`check:deps`）・型チェック・テストを動かす CI の PR（#5）がマージ待ち
- [ ] **依存パッケージの更新の通知を有効にする**：GitHub の Dependabot alerts が無効。有効にするか、CI に依存の点検を足す
- [ ] **サーバーの結合テスト・E2E を CI で動かすか決める**：今は Docker が要るので手元で流している

## 6. 要確認事項（仕様 §19）

回答が無いものは「推奨」で実装している。推奨の無い Q7・Q8 は上の 4 章。ほかの項目（Q1〜Q6、Q9〜Q13）も、配布の前に推奨のままでよいかを確かめる。

## タスクの書き方

- 1 つの作業を 1 つのチェックボックスにし、分類ごとの節に足す。
- 終わったら消す（履歴は git に任せる）。仕様が変わるものは、`docs/spec.md` か `docs/spec-review.md` も合わせて直す。
