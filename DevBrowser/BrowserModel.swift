import Foundation
import Combine
import WebKit
import Photos

/// 全タブ共通の設定（注入ON/OFF・ユーザーエージェント）
@MainActor
final class BrowserSettings: ObservableObject {
    @Published var injectionEnabled: Bool = UserDefaults.standard.object(forKey: "devbrowser_injection") as? Bool ?? true {
        didSet { UserDefaults.standard.set(injectionEnabled, forKey: "devbrowser_injection") }
    }
    @Published var userAgentKind = "iphone"

    /// 種別ごとのUA文字列。
    /// 標準（customUserAgent = nil）のWebView UAは "Version/… Safari/…" を含まず、
    /// x.com がサーバー側で x-safari- 引き継ぎURLへ飛ばしてループするため、必ずフルSafari UAを使う
    static func userAgentString(for kind: String) -> String {
        switch kind {
        case "mac":
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
        case "ipad":
            return "Mozilla/5.0 (iPad; CPU OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1"
        default:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }
    }

    var userAgentString: String {
        Self.userAgentString(for: userAgentKind)
    }
}

/// タブ全体の管理（設定の変更を全タブへ反映する）
@MainActor
final class TabsModel: ObservableObject {
    let settings = BrowserSettings()
    @Published var tabs: [BrowserModel] = []
    @Published var activeTabID = UUID()
    private var activeSubscription: AnyCancellable?
    private var settingsCancellables: Set<AnyCancellable> = []

    init() {
        let first = BrowserModel(settings: settings)
        tabs = [first]
        activeTabID = first.id
        subscribeToActive()

        // 設定の変更を画面（UA表示・注入ボタン）へ伝える
        settings.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &settingsCancellables)

        // 注入ON/OFF: 全タブのユーザースクリプトを差し替え、表示中のタブは再読み込みする
        settings.$injectionEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                Task { @MainActor in
                    guard let self else { return }
                    for tab in self.tabs {
                        tab.updateInjectionScript(enabled: enabled)
                    }
                    if !self.activeTab.showingStartPage {
                        self.activeTab.webView.reload()
                    }
                }
            }
            .store(in: &settingsCancellables)

        // UA変更: 全タブに適用し、表示中のタブは再読み込みする
        settings.$userAgentKind
            .dropFirst()
            .sink { [weak self] kind in
                Task { @MainActor in
                    guard let self else { return }
                    let ua = BrowserSettings.userAgentString(for: kind)
                    for tab in self.tabs {
                        tab.webView.customUserAgent = ua
                    }
                    if !self.activeTab.showingStartPage {
                        self.activeTab.webView.reload()
                    }
                }
            }
            .store(in: &settingsCancellables)
    }

    var activeTab: BrowserModel {
        tabs.first { $0.id == activeTabID } ?? tabs[0]
    }

    func addTab() {
        let tab = BrowserModel(settings: settings)
        tabs.append(tab)
        activate(tab)
    }

    func closeTab(_ tab: BrowserModel) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            let fresh = BrowserModel(settings: settings)
            tabs = [fresh]
            activate(fresh)
        } else if activeTabID == tab.id {
            activate(tabs[min(index, tabs.count - 1)])
        }
    }

    func activate(_ tab: BrowserModel) {
        activeTabID = tab.id
        subscribeToActive()
    }

    /// 表示中タブの状態変化を画面へ伝える
    private func subscribeToActive() {
        activeSubscription = activeTab.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

/// 1タブ分の状態とWebView
@MainActor
final class BrowserModel: ObservableObject, Identifiable {
    let id = UUID()
    let settings: BrowserSettings
    let webView: WKWebView
    private let coordinator: WebViewCoordinator
    private var observations: [NSKeyValueObservation] = []

    @Published var urlText = ""
    @Published var showingStartPage = true
    @Published var pageTitle = ""
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var consoleEntries: [ConsoleEntry] = []
    @Published var networkEntries: [NetworkEntry] = []
    @Published var picked: PickedElement?
    @Published var pickerOn = false
    @Published var pageImages: [PageImage]?
    @Published var imageMessage: String?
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
    /// window.open で開かれたポップアップ（Googleログイン等）。opener関係を保つため実物の子WebViewを持つ
    @Published var popupWebView: WKWebView?

    var injectionEnabled: Bool {
        get { settings.injectionEnabled }
        set { settings.injectionEnabled = newValue }
    }

    var userAgentKind: String {
        get { settings.userAgentKind }
        set { settings.userAgentKind = newValue }
    }

    var userAgentString: String {
        settings.userAgentString
    }

    /// タブバーに出す名前
    var tabTitle: String {
        if showingStartPage { return "スタート" }
        if !pageTitle.isEmpty { return pageTitle }
        let host = currentHost
        return host.isEmpty ? "タブ" : host
    }

    init(settings: BrowserSettings) {
        self.settings = settings
        let coordinator = WebViewCoordinator()
        self.coordinator = coordinator

        let controller = WKUserContentController()
        controller.add(coordinator, name: "console")
        controller.add(coordinator, name: "network")
        controller.add(coordinator, name: "picked")
        if settings.injectionEnabled {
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
        self.webView = webView
        coordinator.model = self
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = settings.userAgentString
        startObserving()
    }

    private func startObserving() {
        observations = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromWebView() }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromWebView() }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromWebView() }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromWebView() }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromWebView() }
            },
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromWebView() }
            },
        ]
    }

    /// 注入スクリプトの付け外し（次の読み込みから有効）
    func updateInjectionScript(enabled: Bool) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        if enabled {
            controller.addUserScript(WKUserScript(
                source: InjectionJS.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }
        injectAlive = nil
    }

    func closePopup() {
        popupWebView = nil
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
        showingStartPage = false
        webView.load(URLRequest(url: url))
    }

    /// スタートページのショートカットなどから直接開く
    func loadURL(_ string: String) {
        urlText = string
        loadAddress()
    }

    /// スタートページに戻る（開いていたページは裏に残る）
    func goHome() {
        showingStartPage = true
        urlText = ""
        addressMessage = nil
        loadErrorMessage = nil
    }

    func reload() {
        loadErrorMessage = nil
        webView.reload()
    }
    func stop() { webView.stopLoading() }
    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func syncFromWebView() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
        pageTitle = webView.title ?? ""
        // スタートページ表示中はURL欄を空のままにする（入力中の文字も上書きしない）
        if !showingStartPage, let url = webView.url {
            urlText = url.absoluteString
        }
    }

    var currentHost: String {
        if showingStartPage { return "" }
        return webView.url?.host ?? ""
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
        guard !trimmed.isEmpty else { return }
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
        webView.evaluateJavaScript("window.__devbrowserInstalled === true") { [weak self] result, _ in
            Task { @MainActor in
                self?.injectAlive = result as? Bool
            }
        }
    }

    /// 要素・DOM機能の前提として、注入スクリプトをその場で有効化する
    func ensureTools(completion: @escaping () -> Void) {
        if !settings.injectionEnabled {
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
                self.webView.evaluateJavaScript("window.__devbrowserInstalled === true") { [weak self] result, _ in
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
                self.webView.evaluateJavaScript("window.__dbSetPicker && window.__dbSetPicker(true)")
            }
        } else {
            pickerOn = false
            webView.evaluateJavaScript("window.__dbSetPicker && window.__dbSetPicker(false)")
        }
    }

    func handlePicked(_ body: [String: Any]) {
        picked = PickedElement(
            tag: body["tag"] as? String ?? "",
            path: body["path"] as? String ?? "",
            rect: body["rect"] as? String ?? "",
            attributes: (body["attributes"] as? [String: Any] ?? [:]).mapValues { String(describing: $0) },
            styles: (body["styles"] as? [String: Any] ?? [:]).mapValues { String(describing: $0) },
            images: PageImage.parse(body["images"] as? [[String: Any]] ?? []),
            media: PageMedia.parse(body["media"] as? [[String: Any]] ?? []),
            outerHTML: body["outerHTML"] as? String ?? ""
        )
    }

    func fetchDomTree() {
        ensureTools { [weak self] in
            guard let self, self.injectAlive == true else { return }
            self.webView.evaluateJavaScript("window.__dbDomTree ? window.__dbDomTree() : null") { [weak self] result, _ in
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
        webView.evaluateJavaScript("document.documentElement ? document.documentElement.outerHTML : ''") { [weak self] result, _ in
            Task { @MainActor in
                self?.pageSource = result as? String
            }
        }
    }

    // MARK: - 画像の取得・保存

    /// ページ内の全画像を集める（大きい順に並べる）
    func fetchPageImages() {
        ensureTools { [weak self] in
            guard let self, self.injectAlive == true else { return }
            self.webView.evaluateJavaScript("window.__dbPageImages ? window.__dbPageImages() : '[]'") { [weak self] result, _ in
                Task { @MainActor in
                    guard let self,
                          let jsonString = result as? String,
                          let data = jsonString.data(using: .utf8),
                          let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                        self?.elementsMessage = "画像一覧を取得できませんでした。ページを再読み込みしてから試してください。"
                        return
                    }
                    self.pageImages = PageImage.parse(list)
                        .sorted { $0.width * $0.height > $1.width * $1.height }
                }
            }
        }
    }

    /// 画像データをダウンロードする（ログイン中のサイトでも取れるようCookie・Referer・UAを付ける）
    func downloadImageData(_ image: PageImage) async throws -> Data {
        if image.url.hasPrefix("data:") {
            guard let comma = image.url.firstIndex(of: ",") else {
                throw URLError(.badURL)
            }
            let payload = String(image.url[image.url.index(after: comma)...])
            if image.url[..<comma].contains("base64"), let data = Data(base64Encoded: payload) {
                return data
            }
            guard let data = payload.removingPercentEncoding?.data(using: .utf8) else {
                throw URLError(.cannotDecodeContentData)
            }
            return data
        }
        guard let url = URL(string: image.url) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue(settings.userAgentString, forHTTPHeaderField: "User-Agent")
        if let pageURL = webView.url {
            request.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
        }
        if let host = url.host {
            let all: [HTTPCookie] = await withCheckedContinuation { continuation in
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                    continuation.resume(returning: cookies)
                }
            }
            let bare = host.hasPrefix(".") ? String(host.dropFirst()) : host
            let matched = all.filter { cookie in
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return bare == domain || bare.hasSuffix("." + domain)
            }
            if !matched.isEmpty {
                request.setValue(matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                                 forHTTPHeaderField: "Cookie")
            }
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "DevBrowser", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        return data
    }

    /// 1枚を写真ライブラリに保存する。成功したらtrue
    @discardableResult
    func saveImageToPhotos(_ image: PageImage) async -> Bool {
        do {
            let data = try await downloadImageData(image)
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                imageMessage = "写真への追加が許可されていません。設定アプリでこのアプリの写真アクセスを確認してください。"
                return false
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            return true
        } catch {
            imageMessage = "保存に失敗しました：\(error.localizedDescription)"
            return false
        }
    }

    func saveImage(_ image: PageImage) {
        imageMessage = "保存中…"
        Task { @MainActor in
            if await saveImageToPhotos(image) {
                imageMessage = "写真ライブラリに保存しました"
            }
        }
    }

    /// まとめて保存（1×1などのトラッキング画像は除く）
    func saveAllImages(_ images: [PageImage]) {
        let targets = images.filter { !($0.width > 0 && $0.width <= 2 && $0.height <= 2) }
        guard !targets.isEmpty else {
            imageMessage = "保存できる画像がありません"
            return
        }
        Task { @MainActor in
            var saved = 0
            var failed = 0
            for (index, image) in targets.enumerated() {
                imageMessage = "保存中… \(index + 1)/\(targets.count)"
                if await saveImageToPhotos(image) {
                    saved += 1
                } else {
                    failed += 1
                }
            }
            imageMessage = failed == 0
                ? "\(saved)枚すべて保存しました"
                : "\(saved)枚を保存しました（\(failed)枚失敗）"
        }
    }

    // MARK: - 音声・動画のダウンロード

    @Published var downloadedMediaURL: URL?

    /// 音声・動画をファイルとしてダウンロードし、共有シートで保存できるようにする。
    /// 動画は写真ライブラリへの保存も試みる。
    func downloadMedia(_ media: PageMedia) {
        if media.isBlob {
            imageMessage = "このプレイヤーはblob再生のため、直接ダウンロードできません。候補のURLがあればそちらを試してください。"
            return
        }
        if media.isHLS {
            imageMessage = "HLS（.m3u8）配信のため、そのままでは1ファイルにできません。URLコピーで控えてください。"
            return
        }
        // data:埋め込み（base64）はその場でファイルに書き出す
        if media.isData {
            imageMessage = "\(media.kindText)を保存中…"
            Task { @MainActor in
                do {
                    guard let comma = media.url.firstIndex(of: ",") else {
                        throw URLError(.badURL)
                    }
                    let header = media.url[..<comma]
                    let payload = String(media.url[media.url.index(after: comma)...])
                    let data: Data
                    if header.contains("base64") {
                        guard let decoded = Data(base64Encoded: payload,
                                                 options: .ignoreUnknownCharacters) else {
                            throw URLError(.cannotDecodeContentData)
                        }
                        data = decoded
                    } else {
                        guard let decoded = payload.removingPercentEncoding?
                            .data(using: .utf8) else {
                            throw URLError(.cannotDecodeContentData)
                        }
                        data = decoded
                    }
                    let dest = FileManager.default.temporaryDirectory
                        .appendingPathComponent(media.fileName)
                    try data.write(to: dest, options: .atomic)
                    downloadedMediaURL = dest
                    let sizeText = ByteCountFormatter.string(
                        fromByteCount: Int64(data.count), countStyle: .file)
                    imageMessage = "\(media.kindText)を保存しました（\(sizeText)）。共有先で「ファイルに保存」を選んでください。"
                } catch {
                    imageMessage = "ダウンロードに失敗しました：\(error.localizedDescription)"
                }
            }
            return
        }
        guard let url = URL(string: media.url) else {
            imageMessage = "ダウンロードに失敗しました：URLが不正です"
            return
        }
        imageMessage = "\(media.kindText)をダウンロード中…"
        Task { @MainActor in
            do {
                var request = URLRequest(url: url)
                request.setValue(settings.userAgentString, forHTTPHeaderField: "User-Agent")
                if let pageURL = webView.url {
                    request.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
                }
                if let host = url.host {
                    let all: [HTTPCookie] = await withCheckedContinuation { continuation in
                        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                            continuation.resume(returning: cookies)
                        }
                    }
                    let bare = host.hasPrefix(".") ? String(host.dropFirst()) : host
                    let matched = all.filter { cookie in
                        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                        return bare == domain || bare.hasSuffix("." + domain)
                    }
                    if !matched.isEmpty {
                        request.setValue(matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                                         forHTTPHeaderField: "Cookie")
                    }
                }
                let (tempURL, response) = try await URLSession.shared.download(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(domain: "DevBrowser", code: http.statusCode,
                                  userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
                }
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent(media.fileName)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tempURL, to: dest)
                let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? nil
                let sizeText = size.map {
                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                } ?? ""
                if media.kind == "video" {
                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    if status == .authorized || status == .limited {
                        try? await PHPhotoLibrary.shared().performChanges {
                            PHAssetCreationRequest.forAsset()
                                .addResource(with: .video, fileURL: dest, options: nil)
                        }
                    }
                }
                downloadedMediaURL = dest
                imageMessage = "\(media.kindText)をダウンロードしました（\(sizeText)）。共有先で「ファイルに保存」を選んでください。"
            } catch {
                imageMessage = "ダウンロードに失敗しました：\(error.localizedDescription)"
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
}
