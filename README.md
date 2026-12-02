# Devブラウザ（DevBrowser）スターター v1.0

開発者ツール付きの小さなブラウザ。コンソール・要素（Elements）・Network・Cookie・データ削除がアプリ内で使えます。

- バンドルID：com.example.devbrowser
- 表示名：Devブラウザ
- iOS 17以上（LiveContainer想定）

## 使い方

1. このフォルダの中身をGitHubリポジトリにアップロード（GHUploader等）
2. GitHub Actionsでビルドし、ArtifactsのIPAをLiveContainerに取り込む
3. 起動するとブラウザが開きます（初期表示は x.com）。下部の「ツール」でパネル開閉

## 機能

- ブラウザ：URLバー（検索語はGoogle検索）、戻る/進む/再読み込み、UA切替（iPhone/Mac/iPad）
- コンソール：ページの console.log / エラー / 未処理のPromise拒否を表示。下の入力欄から任意のJavaScriptを実行でき、結果が返ります
- 要素：「要素を選択」を押してページ内をタップすると、その要素の属性・主要スタイル・outerHTMLを表示。DOMツリー表示とソース表示もあり
- Network：fetch / XMLHttpRequest の通信（メソッド・URL・ステータス・時間・同一オリジン等のレスポンス先頭2,000文字）を記録。「リソース更新」で Performance API 経由の全リソース（画像/CSS/JS等）一覧も取り込みます
  - WebKitの制約上、エンジン内部のリダイレクト詳細・WebSocketの中身・証明書情報は見られません
- Cookie：全Cookieを一覧表示（HttpOnlyも見えます）。値のコピー、現在のサイト分を「name=value; ...」形式でまとめてコピー、個別削除が可能
- データ：キャッシュ / Cookie / ローカルストレージ等を種類別または一括で削除

## 注意

- JSの alert / confirm / prompt は自動でキャンセル扱いになり、内容はコンソールに記録されます
- Cookieにはログイン情報が含まれます。取り扱いに注意してください（このアプリはCookieを端末外に送信しません）
