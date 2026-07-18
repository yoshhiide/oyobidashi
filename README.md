# Oyobidashi

Oyobidashi は、macOS の仮想デスクトップ（Spaces）にまたがるウィンドウ配置を保存し、現在の Oyobidashi がある画面・Desktop へ復元するユーティリティです。ディスプレイの接続変更、Desktop の切り替え、アプリの再起動後に、作業環境を組み直せます。

## 主な機能

- 現在の Space、またはすべてのユーザー Space のウィンドウ配置を保存
- 保存済み配置を現在の画面・Desktop へ復元
- 複数ディスプレイと複数 Space を考慮したフレーム配置
- 同一アプリの複数ウィンドウやアプリ再起動後のウィンドウを安全に照合
- お気に入りと通常履歴を分けた履歴管理

## 動作要件

- macOS 14 以降
- Apple Silicon Mac
- アクセシビリティ権限

同一物理画面内の別 Desktop にある他アプリのウィンドウを集約するには、リレーに使う2台目の接続ディスプレイが必要です。利用できない場合、Oyobidashi は対象ウィンドウを変更せず理由を表示します。

## 使い方

1. `Oyobidashi.app` を起動し、システム設定の「プライバシーとセキュリティ」>「アクセシビリティ」で許可します。
2. **SAVE CURRENT SPACE** または **SAVE ALL SPACES** でレイアウトを保存します。
3. 履歴項目の **RESTORE** を選ぶと、Oyobidashi がある画面・Desktop に保存済みのウィンドウを集約して復元します。

## ソースからビルド

```bash
swift build -c release --package-path Oyobidashi
./scripts/bundle.sh
```

`Oyobidashi.app` と `Oyobidashi_Installer.dmg` を作成するには、ログインキーチェーンに有効な `Developer ID Application` 証明書が必要です。アプリは private macOS Space API を使用するため、Mac App Store ではなく直接配布を想定しています。

## License

Apache-2.0. See [LICENSE](LICENSE).
