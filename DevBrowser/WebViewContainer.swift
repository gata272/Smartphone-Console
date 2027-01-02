import SwiftUI
import WebKit

/// タブが持つWKWebViewをそのまま表示する（タブ切替時は .id で作り直す）
struct WebViewContainer: UIViewRepresentable {
    var model: BrowserModel

    func makeUIView(context: Context) -> WKWebView {
        model.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// ポップアップ用に既存のWKWebViewをそのまま表示する
struct PopupWebView: UIViewRepresentable {
    var webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// 1タブ分のWebViewデリゲートとスクリプトメッセージ受け口
final class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    weak var model: BrowserModel?

    // MARK: - スクリプトメッセージ

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let model else { return }
        let name = message.name
        Task { @MainActor in
            switch name {
            case "console":
                model.addConsole(level: body["level"] as? String ?? "log",
                                 text: body["text"] as? String ?? "")
            case "network":
                model.handleNetwork(body)
            case "picked":
                model.handlePicked(body)
            default:
                break
            }
        }
    }

    // MARK: - リンク長押しメニュー

    func webView(_ webView: WKWebView,
                 contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let linkURL = elementInfo.linkURL else {
            completionHandler(nil)
            return
        }
        let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let openNewTab = UIAction(title: "新しいタブで開く",
                                      image: UIImage(systemName: "plus.square.on.square")) { _ in
                guard let model = self?.model else { return }
                Task { @MainActor in
                    model.onOpenLinkInNewTab?(linkURL)
                }
            }
            let bookmark = UIAction(title: "ブックマークに追加",
                                    image: UIImage(systemName: "bookmark")) { _ in
                guard let model = self?.model else { return }
                Task { @MainActor in
                    model.onBookmarkLink?(linkURL)
                }
            }
            let copy = UIAction(title: "リンクをコピー",
                                image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = linkURL.absoluteString
            }
            return UIMenu(title: linkURL.absoluteString, children: [openNewTab, bookmark, copy])
        }
        completionHandler(configuration)
    }

    // MARK: - ナビゲーション

    /// Webコンテンツプロセスが終了したら（メモリ不足等）自動で再読み込みする
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let model else { return }
        Task { @MainActor in
            if !model.showingStartPage {
                webView.reload()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loopWarned = false
        guard let model else { return }
        Task { @MainActor in
            model.loadErrorMessage = nil
            model.syncFromWebView()
            model.handleDidFinish()
            model.fetchCookies()
            model.checkInjection()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportLoadError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportLoadError(error)
    }

    private func reportLoadError(_ error: Error) {
        let nsError = error as NSError
        // 別ページへの遷移などで中断されただけの場合はエラーにしない
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        guard let model else { return }
        Task { @MainActor in
            model.addConsole(level: "error", text: "読み込み失敗：\(error.localizedDescription)")
            model.loadErrorMessage = "ページを読み込めませんでした（\(error.localizedDescription)）。アドレスと通信を確かめて、再読み込みしてください。"
            model.syncFromWebView()
        }
    }

    // MARK: - ナビゲーション可否

    private var recentMainFrameLoads: [(url: String, date: Date)] = []
    private var loopWarned = false

    /// 同じURLが短時間に繰り返されたらリダイレクトループとして止める
    private func isRedirectLoop(_ url: URL) -> Bool {
        let key = url.absoluteString
        let now = Date()
        recentMainFrameLoads.append((key, now))
        recentMainFrameLoads.removeAll { now.timeIntervalSince($0.date) > 10 }
        let count = recentMainFrameLoads.filter { $0.url == key }.count
        return count >= 5
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if navigationAction.targetFrame?.isMainFrame == true,
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           isRedirectLoop(url) {
            decisionHandler(.cancel)
            webView.stopLoading()
            if !loopWarned {
                loopWarned = true
                if let model {
                    Task { @MainActor in
                        model.addConsole(level: "warn", text: "リダイレクトのループを検知して停止しました。下部バーの「…」メニューで注入をOFFにすると表示できる場合があります")
                        model.loadErrorMessage = "リダイレクトのループを検知して停止しました。下部バーの「…」メニューで注入をOFFにしてから、再読み込みしてみてください。"
                    }
                }
            }
            return
        }
        // 音声・動画ファイルへのリンクは、プレイヤーで開かずダウンロードする
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           BrowserModel.directMedia(from: url) != nil {
            decisionHandler(.cancel)
            if let model {
                Task { @MainActor in model.downloadDirectMedia(url) }
            }
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "data", "blob"].contains(scheme) {
            decisionHandler(.allow)
            return
        }
        // x-safari-https://... （Safariへの引き継ぎ用URL）は中身のURLをそのまま開く
        let raw = url.absoluteString
        if raw.hasPrefix("x-safari-"), let inner = URL(string: String(raw.dropFirst("x-safari-".count))) {
            decisionHandler(.cancel)
            webView.load(URLRequest(url: inner))
            return
        }
        // その他のカスタムスキーム（アプリ起動用リンク）は開かず、コンソールに記録する
        decisionHandler(.cancel)
        if let model {
            Task { @MainActor in
                model.addConsole(level: "info", text: "外部アプリ用リンクのため開きませんでした：\(raw)")
            }
        }
    }

    // target=_blank や window.open は本物の子WebView（ポップアップ）として開く。
    // Googleログイン（GSI）はポップアップ側の gsi/transform が window.opener へ
    // 結果を postMessage して自分を閉じる仕組みのため、同じWebViewで開くと
    // opener が無く、その画面で止まってしまう。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let model else { return nil }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.allowsBackForwardNavigationGestures = true
        MainActor.assumeIsolated {
            popup.customUserAgent = model.settings.userAgentString
            model.popupWebView = popup
            model.addConsole(level: "info", text: "ポップアップを開きました：\(navigationAction.request.url?.absoluteString ?? "")")
        }
        return popup
    }

    // ページ側が window.close() したらポップアップを閉じる
    func webViewDidClose(_ webView: WKWebView) {
        guard let model else { return }
        MainActor.assumeIsolated {
            if model.popupWebView === webView {
                model.popupWebView = nil
            }
        }
    }

    // MARK: - JSダイアログ（コンソールに記録して閉じる）

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        if let model {
            Task { @MainActor in
                model.addConsole(level: "info", text: "alert：\(message)")
            }
        }
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        if let model {
            Task { @MainActor in
                model.addConsole(level: "info", text: "confirm：\(message) → キャンセル扱い")
            }
        }
        completionHandler(false)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        if let model {
            Task { @MainActor in
                model.addConsole(level: "info", text: "prompt：\(prompt) → キャンセル扱い")
            }
        }
        completionHandler(nil)
    }
}
