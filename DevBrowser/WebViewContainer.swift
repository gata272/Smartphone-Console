import SwiftUI
import WebKit

struct WebViewContainer: UIViewRepresentable {
    @ObservedObject var model: BrowserModel

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "console")
        controller.add(context.coordinator, name: "network")
        controller.add(context.coordinator, name: "picked")
        if model.injectionEnabled {
            controller.addUserScript(WKUserScript(
                source: InjectionJS.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = model.userAgentString
        context.coordinator.startObserving(webView)
        MainActor.assumeIsolated {
            model.attach(webView)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var model: BrowserModel
        private var observations: [NSKeyValueObservation] = []

        init(model: BrowserModel) {
            self.model = model
        }

        func startObserving(_ webView: WKWebView) {
            observations = [
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.model.syncFromWebView() }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.model.syncFromWebView() }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.model.syncFromWebView() }
                },
                webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.model.syncFromWebView() }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.model.syncFromWebView() }
                },
            ]
        }

        // MARK: - スクリプトメッセージ

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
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

        // MARK: - ナビゲーション

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loopWarned = false
            Task { @MainActor in
                model.loadErrorMessage = nil
                model.syncFromWebView()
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
                    Task { @MainActor in
                        model.addConsole(level: "warn", text: "リダイレクトのループを検知して停止しました。下部バーの「注入」をOFFにすると表示できる場合があります")
                        model.loadErrorMessage = "リダイレクトのループを検知して停止しました。下部バーで注入をOFFにしてから、再読み込みしてみてください。"
                    }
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
            Task { @MainActor in
                model.addConsole(level: "info", text: "外部アプリ用リンクのため開きませんでした：\(raw)")
            }
        }

        // target=_blank や window.open は本物の子WebView（ポップアップ）として開く。
        // Googleログイン（GSI）はポップアップ側の gsi/transform が window.opener へ
        // 結果を postMessage して自分を閉じる仕組みのため、同じWebViewで開くと
        // opener が無く、その画面で止まってしまう。
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            let popup = WKWebView(frame: .zero, configuration: configuration)
            popup.navigationDelegate = self
            popup.uiDelegate = self
            popup.allowsBackForwardNavigationGestures = true
            MainActor.assumeIsolated {
                popup.customUserAgent = model.userAgentString
                model.popupWebView = popup
                model.addConsole(level: "info", text: "ポップアップを開きました：\(navigationAction.request.url?.absoluteString ?? "")")
            }
            return popup
        }

        // ページ側が window.close() したらポップアップを閉じる
        func webViewDidClose(_ webView: WKWebView) {
            MainActor.assumeIsolated {
                if model.popupWebView === webView {
                    model.popupWebView = nil
                }
            }
        }

        // MARK: - JSダイアログ（コンソールに記録して閉じる）

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            Task { @MainActor in
                model.addConsole(level: "info", text: "alert：\(message)")
            }
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            Task { @MainActor in
                model.addConsole(level: "info", text: "confirm：\(message) → キャンセル扱い")
            }
            completionHandler(false)
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            Task { @MainActor in
                model.addConsole(level: "info", text: "prompt：\(prompt) → キャンセル扱い")
            }
            completionHandler(nil)
        }
    }
}

/// ポップアップ用に既存のWKWebViewをそのまま表示する
struct PopupWebView: UIViewRepresentable {
    var webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
