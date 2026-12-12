import Foundation
import Combine
import WebKit

@MainActor
final class BrowserModel: ObservableObject {
    @Published var urlText = "https://x.com"
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var consoleEntries: [ConsoleEntry] = []
    @Published var networkEntries: [NetworkEntry] = []
    @Published var picked: PickedElement?
    @Published var pickerOn = false
    @Published var domRoot: DOMNode?
    @Published var pageSource: String?
    @Published var cookies: [HTTPCookie] = []
    @Published var dataMessage: String?
    @Published var injectAlive: Bool?
    @Published var elementsMessage: String?
    /// アドレス入力の不備（URLバーのすぐ下に出す）
    @Published var addressMessage: String?
    /// ページ読み込みの失敗（直し方つきでURLバーのすぐ下に出す）
    @Published var loadErrorMessage: String?
    @Published var userAgentKind = "iphone"
    @Published var injectionEnabled: Bool = UserDefaults.standard.object(forKey: "devbrowser_injection") as? Bool ?? true {
        didSet { UserDefaults.standard.set(injectionEnabled, forKey: "devbrowser_injection") }
    }

    weak var webView: WKWebView?
    private var didLoadInitial = false

    func attach(_ webView: WKWebView) {
        self.webView = webView
        if !didLoadInitial {
            didLoadInitial = true
            loadAddress()
        } else {
            // WebView再生成時（注入ON/OFF切替など）は現在のURLを開き直す
            loadAddress()
        }
    }

    // MARK: - ナビゲーション

    func normalizedURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed.contains(" ") || (!trimmed.contains(".") && !trimmed.contains("://")) {
            var components = URLComponents(string: "https://www.google.com/search")
            components?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
            return components?.url
        }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        return URL(string: withScheme)
    }

    func loadAddress() {
        if urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addressMessage = "アドレスが空です。URLか検索語を入れて、もう一度実行してください。"
            return
        }
        guard let url = normalizedURL(from: urlText) else {
            addressMessage = "このアドレスは開けません。URLの綴りを確かめて、もう一度実行してください。"
            return
        }
        addressMessage = nil
        loadErrorMessage = nil
        webView?.load(URLRequest(url: url))
    }

    func reload() {
        loadErrorMessage = nil
        webView?.reload()
    }
    func stop() { webView?.stopLoading() }
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }

    func syncFromWebView() {
        guard let webView else { return }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
        if let url = webView.url {
            urlText = url.absoluteString
        }
    }

    var currentHost: String {
        webView?.url?.host ?? ""
    }

    // MARK: - コンソール

    func addConsole(level: String, text: String) {
        consoleEntries.append(ConsoleEntry(level: level, text: text))
        if consoleEntries.count > 500 {
            consoleEntries.removeFirst(consoleEntries.count - 500)
        }
    }

    func clearConsole() {
        consoleEntries = []
    }

    func evaluateConsole(_ js: String) {
        let trimmed = js.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let webView else { return }
        addConsole(level: "input", text: "> " + trimmed)
        webView.evaluateJavaScript(trimmed) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.addConsole(level: "error", text: error.localizedDescription)
                } else if let result {
                    self.addConsole(level: "result", text: Self.describe(result))
                } else {
                    self.addConsole(level: "result", text: "undefined")
                }
            }
        }
    }

    static func describe(_ value: Any) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return String(describing: value)
    }

    // MARK: - ネットワーク

    func handleNetwork(_ body: [String: Any]) {
        let phase = body["phase"] as? String ?? ""
        let id = body["id"] as? String ?? UUID().uuidString
        if phase == "start" {
            networkEntries.append(NetworkEntry(
                id: id,
                kind: body["kind"] as? String ?? "",
                method: body["method"] as? String ?? "GET",
                url: body["url"] as? String ?? "",
                status: nil,
                durationMs: nil,
                responsePreview: nil
            ))
            trimNetwork()
        } else if phase == "end" {
            let status = body["status"] as? Int
            let duration = body["duration"] as? Int
            let response = (body["response"] as? String) ?? (body["error"] as? String)
            if let index = networkEntries.firstIndex(where: { $0.id == id }) {
                networkEntries[index].status = status
                networkEntries[index].durationMs = duration
                networkEntries[index].responsePreview = response
            } else {
                networkEntries.append(NetworkEntry(
                    id: id,
                    kind: body["kind"] as? String ?? "",
                    method: body["method"] as? String ?? "GET",
                    url: body["url"] as? String ?? "",
                    status: status,
                    durationMs: duration,
                    responsePreview: response
                ))
                trimNetwork()
            }
        }
    }

    private func trimNetwork() {
        if networkEntries.count > 300 {
            networkEntries.removeFirst(networkEntries.count - 300)
        }
    }

    func clearNetwork() {
        networkEntries = []
    }

    /// Performance APIから読み込み済みリソースを取り込む
    func refreshResources() {
        guard let webView else { return }
        webView.evaluateJavaScript("window.__dbResources ? window.__dbResources() : '[]'") { [weak self] result, _ in
            Task { @MainActor in
                guard let self,
                      let jsonString = result as? String,
                      let data = jsonString.data(using: .utf8),
                      let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
                let known = Set(self.networkEntries.filter { $0.kind == "resource" }.map(\.url))
                for (index, item) in list.enumerated() {
                    guard let name = item["name"] as? String, !known.contains(name) else { continue }
                    self.networkEntries.append(NetworkEntry(
                        id: "res-\(index)-\(name.hashValue)",
                        kind: "resource",
                        method: (item["type"] as? String) ?? "resource",
                        url: name,
                        status: (item["status"] as? Int).flatMap { $0 == 0 ? nil : $0 },
                        durationMs: item["duration"] as? Int,
                        responsePreview: nil
                    ))
                }
                self.trimNetwork()
            }
        }
    }

    /// 注入スクリプトが現在のページで生きているか確認する
    func checkInjection() {
        guard let webView else { return }
        webView.evaluateJavaScript("window.__devbrowserInstalled === true") { [weak self] result, _ in
            Task { @MainActor in
                self?.injectAlive = result as? Bool
            }
        }
    }

    /// 要素・DOM機能の前提として、注入スクリプトをその場で有効化する
    func ensureTools(completion: @escaping () -> Void) {
        guard let webView else {
            completion()
            return
        }
        if !injectionEnabled {
            elementsMessage = "この機能には「注入」ONが必要です。下部バーの「注入」をONにしてから、もう一度押してください。"
            completion()
            return
        }
        webView.evaluateJavaScript(InjectionJS.source) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else {
                    completion()
                    return
                }
                webView.evaluateJavaScript("window.__devbrowserInstalled === true") { [weak self] result, _ in
                    Task { @MainActor in
                        guard let self else {
                            completion()
                            return
                        }
                        self.injectAlive = result as? Bool
                        if self.injectAlive == true {
                            self.elementsMessage = nil
                        } else {
                            self.elementsMessage = "ツール用スクリプトを有効化できませんでした。ページを再読み込みしてから試してください。"
                        }
                        completion()
                    }
                }
            }
        }
    }

    // MARK: - Elements

    func setPicker(_ on: Bool) {
        if on {
            ensureTools { [weak self] in
                guard let self, self.injectAlive == true else { return }
                self.pickerOn = true
                self.webView?.evaluateJavaScript("window.__dbSetPicker && window.__dbSetPicker(true)")
            }
        } else {
            pickerOn = false
            webView?.evaluateJavaScript("window.__dbSetPicker && window.__dbSetPicker(false)")
        }
    }

    func handlePicked(_ body: [String: Any]) {
        picked = PickedElement(
            tag: body["tag"] as? String ?? "",
            path: body["path"] as? String ?? "",
            rect: body["rect"] as? String ?? "",
            attributes: (body["attributes"] as? [String: Any] ?? [:]).mapValues { String(describing: $0) },
            styles: (body["styles"] as? [String: Any] ?? [:]).mapValues { String(describing: $0) },
            outerHTML: body["outerHTML"] as? String ?? ""
        )
    }

    func fetchDomTree() {
        ensureTools { [weak self] in
            guard let self, self.injectAlive == true, let webView = self.webView else { return }
            webView.evaluateJavaScript("window.__dbDomTree ? window.__dbDomTree() : null") { [weak self] result, _ in
                Task { @MainActor in
                    guard let self,
                          let jsonString = result as? String,
                          let data = jsonString.data(using: .utf8),
                          let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        self?.elementsMessage = "DOMツリーを取得できませんでした。ページを再読み込みしてから試してください。"
                        return
                    }
                    self.domRoot = DOMNode.build(dict, path: "0")
                }
            }
        }
    }

    func fetchSource() {
        guard let webView else { return }
        webView.evaluateJavaScript("document.documentElement ? document.documentElement.outerHTML : ''") { [weak self] result, _ in
            Task { @MainActor in
                self?.pageSource = result as? String
            }
        }
    }

    // MARK: - Cookie

    func fetchCookies() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] all in
            Task { @MainActor in
                self?.cookies = all.sorted { ($0.domain, $0.name) < ($1.domain, $1.name) }
            }
        }
    }

    func deleteCookie(_ cookie: HTTPCookie) {
        WKWebsiteDataStore.default().httpCookieStore.delete(cookie) { [weak self] in
            Task { @MainActor in
                self?.fetchCookies()
            }
        }
    }

    /// 指定ホストに送られるCookieを "name=value; ..." 形式にする
    func cookieHeader(forHost host: String) -> String {
        let bare = host.hasPrefix(".") ? String(host.dropFirst()) : host
        let matched = cookies.filter { cookie in
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return bare == domain || bare.hasSuffix("." + domain) || domain.hasSuffix("." + bare)
        }
        return matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    // MARK: - データ削除

    func clearData(kinds: Set<String>) {
        var types = Set<String>()
        var labels: [String] = []
        if kinds.contains("cache") {
            types.insert(WKWebsiteDataTypeDiskCache)
            types.insert(WKWebsiteDataTypeMemoryCache)
            types.insert(WKWebsiteDataTypeOfflineWebApplicationCache)
            labels.append("キャッシュ")
        }
        if kinds.contains("cookies") {
            types.insert(WKWebsiteDataTypeCookies)
            labels.append("Cookie")
        }
        if kinds.contains("storage") {
            types.insert(WKWebsiteDataTypeLocalStorage)
            types.insert(WKWebsiteDataTypeSessionStorage)
            types.insert(WKWebsiteDataTypeIndexedDBDatabases)
            types.insert(WKWebsiteDataTypeWebSQLDatabases)
            labels.append("ストレージ")
        }
        guard !types.isEmpty else { return }
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: Date.distantPast) { [weak self] in
            Task { @MainActor in
                self?.dataMessage = "\(labels.joined(separator: "と"))を削除しました"
                self?.fetchCookies()
            }
        }
    }

    // MARK: - ユーザーエージェント

    /// 種別ごとのUA文字列。
    /// 標準（customUserAgent = nil）のWebView UAは "Version/… Safari/…" を含まず、
    /// x.com がサーバー側で x-safari- 引き継ぎURLへ飛ばしてループするため、必ずフルSafari UAを使う
    var userAgentString: String? {
        switch userAgentKind {
        case "mac":
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
        case "ipad":
            return "Mozilla/5.0 (iPad; CPU OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1"
        default:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }
    }

    func applyUserAgent() {
        webView?.customUserAgent = userAgentString
        webView?.reload()
    }
}
