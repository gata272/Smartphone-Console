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

/// 永続化する1タブ分の状態（タスクキル後の復元用）
struct PersistedTabState: Codable {
    var id: UUID
    var urlString: String?
    var title: String
    var showingStartPage: Bool
    var isLocked: Bool? = nil
    var isMuted: Bool? = nil
}

/// ブックマーク1件
struct BookmarkEntry: Codable, Identifiable {
    var id: UUID = UUID()
    var urlString: String
    var title: String
    var addedAt: Date
}

/// 履歴1件
struct HistoryEntry: Codable, Identifiable {
    var id: UUID = UUID()
    var urlString: String
    var title: String
    var visitedAt: Date
}

/// 永続化する1ウィンドウ分の状態
struct PersistedWindowState: Codable {
    var id: UUID
    var name: String
    /// 既存データ（従来の共通ストア）を引き継ぐ最初のウィンドウかどうか
    var usesDefaultDataStore: Bool
    var activeTabID: UUID
    var tabs: [PersistedTabState]
}

/// 永続化するブラウザ全体の状態
struct PersistedBrowserState: Codable {
    var activeWindowID: UUID
    var nextWindowNumber: Int
    var windows: [PersistedWindowState]
}

/// 1ウィンドウ分の状態。タブとは別に複数持てて、Cookie・キャッシュ等の
/// サイトデータはウィンドウごとに分離される（WKWebsiteDataStoreを分ける）。
@MainActor
final class BrowserWindowModel: ObservableObject, Identifiable {
    let id: UUID
    @Published var name: String
    let usesDefaultDataStore: Bool
    let dataStore: WKWebsiteDataStore
    @Published var tabs: [BrowserModel]
    @Published var activeTabID: UUID

    init(id: UUID, name: String, usesDefaultDataStore: Bool,
         dataStore: WKWebsiteDataStore, tabs: [BrowserModel], activeTabID: UUID) {
        self.id = id
        self.name = name
        self.usesDefaultDataStore = usesDefaultDataStore
        self.dataStore = dataStore
        self.tabs = tabs
        self.activeTabID = activeTabID
    }

    var activeTab: BrowserModel {
        tabs.first { $0.id == activeTabID } ?? tabs[0]
    }
}

/// ウィンドウとタブ全体の管理（設定の変更を全タブへ反映し、構成を永続化する）
@MainActor
final class TabsModel: ObservableObject {
    let settings = BrowserSettings()
    @Published var windows: [BrowserWindowModel] = []
    @Published var activeWindowID = UUID()
    private var nextWindowNumber = 2
    private var activeTabSubscription: AnyCancellable?
    private var activeWindowSubscription: AnyCancellable?
    private var settingsCancellables: Set<AnyCancellable> = []

    private static let stateKey = "devbrowser_windows_v1"
    private static let historyKey = "devbrowser_history_v1"
    @Published var history: [HistoryEntry] = []
    private static let bookmarksKey = "devbrowser_bookmarks_v1"
    @Published var bookmarks: [BookmarkEntry] = []

    init() {
        if let restored = Self.loadPersistedState(), !restored.windows.isEmpty {
            nextWindowNumber = max(2, restored.nextWindowNumber)
            windows = restored.windows.map { windowState in
                makeWindow(from: windowState)
            }
            activeWindowID = windows.first { $0.id == restored.activeWindowID }?.id ?? windows[0].id
        } else {
            // 初回は従来の共通ストアを使うウィンドウを1つ作り、既存のログイン状態を引き継ぐ
            let window = makeWindow(
                from: PersistedWindowState(
                    id: UUID(),
                    name: "ウィンドウ1",
                    usesDefaultDataStore: true,
                    activeTabID: UUID(),
                    tabs: []
                )
            )
            windows = [window]
            activeWindowID = window.id
        }
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            history = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.bookmarksKey),
           let decoded = try? JSONDecoder().decode([BookmarkEntry].self, from: data) {
            bookmarks = decoded
        }
        subscribeToActive()
        // 表示中ウィンドウの表示中タブだけ、復元URLを読み込む（他はタブを開いた時に読み込む）
        activeTab.loadPendingRestoreIfNeeded()
        saveState()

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
                    for tab in self.allTabs {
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
                    for tab in self.allTabs {
                        tab.webView.customUserAgent = ua
                    }
                    if !self.activeTab.showingStartPage {
                        self.activeTab.webView.reload()
                    }
                }
            }
            .store(in: &settingsCancellables)
    }

    // MARK: - 現在のウィンドウ／タブ

    var activeWindow: BrowserWindowModel {
        windows.first { $0.id == activeWindowID } ?? windows[0]
    }

    /// 表示中ウィンドウのタブ一覧
    var tabs: [BrowserModel] {
        activeWindow.tabs
    }

    var activeTabID: UUID {
        activeWindow.activeTabID
    }

    var activeTab: BrowserModel {
        activeWindow.activeTab
    }

    private var allTabs: [BrowserModel] {
        windows.flatMap { $0.tabs }
    }

    // MARK: - ウィンドウ操作

    func addWindow() {
        let window = makeWindow(
            from: PersistedWindowState(
                id: UUID(),
                name: "ウィンドウ\(nextWindowNumber)",
                usesDefaultDataStore: false,
                activeTabID: UUID(),
                tabs: []
            )
        )
        nextWindowNumber += 1
        windows.append(window)
        activateWindow(window)
    }

    /// ウィンドウを閉じる。そのウィンドウ専用のサイトデータ（Cookie・キャッシュ等）も削除する。
    /// 従来の共通ストアを使う最初のウィンドウは、既存データへ到達できなくなるため閉じられない。
    func closeWindow(_ window: BrowserWindowModel) {
        guard windows.count > 1, !window.usesDefaultDataStore,
              let index = windows.firstIndex(where: { $0.id == window.id }) else { return }
        let windowID = window.id
        windows.remove(at: index)
        // データストア削除の前提として、先にタブ（WKWebView）を解放する
        window.tabs = []
        if activeWindowID == windowID {
            activateWindow(windows[min(index, windows.count - 1)])
        } else {
            saveState()
        }
        // メニュー等のクロージャがウィンドウを掴んでいる場合があるため、少し待ってから削除する
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            WKWebsiteDataStore.remove(forIdentifier: windowID) { error in
                guard error != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    WKWebsiteDataStore.remove(forIdentifier: windowID) { _ in }
                }
            }
        }
    }

    func activateWindow(_ window: BrowserWindowModel) {
        activeWindowID = window.id
        subscribeToActive()
        activeTab.loadPendingRestoreIfNeeded()
        saveState()
    }

    func renameActiveWindow(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activeWindow.name = trimmed
        objectWillChange.send()
        saveState()
    }

    // MARK: - タブ操作（表示中ウィンドウに対して）

    func addTab() {
        let window = activeWindow
        let tab = makeTab(windowID: window.id, dataStore: window.dataStore, persisted: nil)
        window.tabs.append(tab)
        activate(tab)
    }

    func closeTab(_ tab: BrowserModel) {
        guard !tab.isLocked else { return }
        let window = activeWindow
        guard let index = window.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        window.tabs.remove(at: index)
        if window.tabs.isEmpty {
            let fresh = makeTab(windowID: window.id, dataStore: window.dataStore, persisted: nil)
            window.tabs = [fresh]
            activate(fresh)
        } else if window.activeTabID == tab.id {
            activate(window.tabs[min(index, window.tabs.count - 1)])
        } else {
            saveState()
        }
    }

    func toggleLock(_ tab: BrowserModel) {
        tab.isLocked.toggle()
        objectWillChange.send()
        saveState()
    }

    func toggleMute(_ tab: BrowserModel) {
        tab.setMuted(!tab.isMuted)
        objectWillChange.send()
        saveState()
    }

    // MARK: - ブックマーク

    func isBookmarked(_ urlString: String) -> Bool {
        bookmarks.contains { $0.urlString == urlString }
    }

    /// 追加できたらtrue、既にあればfalse
    @discardableResult
    func addBookmark(urlString: String, title: String) -> Bool {
        guard !isBookmarked(urlString) else { return false }
        let fallback = URL(string: urlString)?.host ?? urlString
        bookmarks.insert(BookmarkEntry(urlString: urlString,
                                       title: title.isEmpty ? fallback : title,
                                       addedAt: Date()), at: 0)
        saveBookmarks()
        return true
    }

    func removeBookmark(_ entry: BookmarkEntry) {
        bookmarks.removeAll { $0.id == entry.id }
        saveBookmarks()
    }

    func renameBookmark(_ entry: BookmarkEntry, title: String) {
        guard let index = bookmarks.firstIndex(where: { $0.id == entry.id }),
              !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        bookmarks[index].title = title
        saveBookmarks()
    }

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(data, forKey: Self.bookmarksKey)
        }
    }

    // MARK: - 履歴

    func recordHistory(url: URL, title: String) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let entry = HistoryEntry(urlString: url.absoluteString,
                                 title: title.isEmpty ? (url.host ?? url.absoluteString) : title,
                                 visitedAt: Date())
        // 直前と同じURLは時刻だけ更新する
        if let first = history.first, first.urlString == entry.urlString {
            history[0] = entry
        } else {
            history.insert(entry, at: 0)
        }
        if history.count > 500 { history = Array(history.prefix(500)) }
        saveHistory()
    }

    func deleteHistory(_ entry: HistoryEntry) {
        history.removeAll { $0.id == entry.id }
        saveHistory()
    }

    func clearHistory() {
        history = []
        saveHistory()
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    func activate(_ tab: BrowserModel) {
        activeWindow.activeTabID = tab.id
        subscribeToActive()
        tab.loadPendingRestoreIfNeeded()
        saveState()
    }

    // MARK: - 生成と永続化

    private func makeWindow(from state: PersistedWindowState) -> BrowserWindowModel {
        // ウィンドウごとに専用のデータストアを持つ。
        // forIdentifier: のストアは同じUUIDで再取得でき、アプリ終了後も中身が残る（iOS 17+）。
        let dataStore = state.usesDefaultDataStore
            ? WKWebsiteDataStore.default()
            : WKWebsiteDataStore(forIdentifier: state.id)
        let tabStates = state.tabs.isEmpty
            ? [PersistedTabState(id: UUID(), urlString: nil, title: "", showingStartPage: true)]
            : state.tabs
        let tabs = tabStates.map { tabState in
            makeTab(windowID: state.id, dataStore: dataStore, persisted: tabState)
        }
        let activeTabID = tabs.first { $0.id == state.activeTabID }?.id ?? tabs[0].id
        return BrowserWindowModel(
            id: state.id,
            name: state.name,
            usesDefaultDataStore: state.usesDefaultDataStore,
            dataStore: dataStore,
            tabs: tabs,
            activeTabID: activeTabID
        )
    }

    private func makeTab(windowID: UUID, dataStore: WKWebsiteDataStore,
                         persisted: PersistedTabState?) -> BrowserModel {
        let tab = BrowserModel(
            settings: settings,
            id: persisted?.id ?? UUID(),
            windowID: windowID,
            dataStore: dataStore,
            restoredURLString: persisted?.urlString,
            restoredTitle: persisted?.title ?? "",
            showingStartPage: persisted?.showingStartPage ?? true,
            isLocked: persisted?.isLocked ?? false,
            isMuted: persisted?.isMuted ?? false
        )
        tab.onStateChange = { [weak self] in
            self?.saveState()
        }
        tab.onNavigate = { [weak self] url, title in
            self?.recordHistory(url: url, title: title)
        }
        tab.onOpenLinkInNewTab = { [weak self] url in
            guard let self else { return }
            self.addTab()
            self.activeTab.loadURL(url.absoluteString)
        }
        tab.onBookmarkLink = { [weak self, weak tab] url in
            guard let self, let tab else { return }
            let added = self.addBookmark(urlString: url.absoluteString, title: "")
            tab.bookmarkMessage = added ? "ブックマークに追加しました" : "既にブックマーク済みです"
        }
        return tab
    }

    /// ウィンドウ／タブ構成を保存する（タスクキル後の復元用）
    func saveState() {
        let state = PersistedBrowserState(
            activeWindowID: activeWindowID,
            nextWindowNumber: nextWindowNumber,
            windows: windows.map { window in
                PersistedWindowState(
                    id: window.id,
                    name: window.name,
                    usesDefaultDataStore: window.usesDefaultDataStore,
                    activeTabID: window.activeTabID,
                    tabs: window.tabs.map { tab in
                        PersistedTabState(
                            id: tab.id,
                            urlString: tab.persistedURLString,
                            title: tab.pageTitle,
                            showingStartPage: tab.showingStartPage,
                            isLocked: tab.isLocked,
                            isMuted: tab.isMuted
                        )
                    }
                )
            }
        )
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    private static func loadPersistedState() -> PersistedBrowserState? {
        guard let data = UserDefaults.standard.data(forKey: stateKey) else { return nil }
        return try? JSONDecoder().decode(PersistedBrowserState.self, from: data)
    }

    /// 表示中ウィンドウ／タブの状態変化を画面へ伝える
    private func subscribeToActive() {
        activeWindowSubscription = activeWindow.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        activeTabSubscription = activeTab.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

/// 1タブ分の状態とWebView
@MainActor
final class BrowserModel: ObservableObject, Identifiable {
    let id: UUID
    /// このタブが属するウィンドウ
    let windowID: UUID
    /// このウィンドウ専用のサイトデータストア（Cookie・キャッシュ等はウィンドウごとに分離）
    let dataStore: WKWebsiteDataStore
    let settings: BrowserSettings
    let webView: WKWebView
    /// URL・タイトル・スタートページ表示が変わったときに呼ばれる（構成の永続化用）
    var onStateChange: (() -> Void)?
    /// ページ読み込み完了時に呼ばれる（履歴記録用）
    var onNavigate: ((URL, String) -> Void)?
    /// リンク長押しでブックマーク追加が選ばれたときに呼ばれる
    var onBookmarkLink: ((URL) -> Void)?
    /// リンク長押しで「新しいタブで開く」が選ばれたときに呼ばれる
    var onOpenLinkInNewTab: ((URL) -> Void)?
    /// ブックマーク追加の結果を画面に出すための通知文
    @Published var bookmarkMessage: String?
    /// 復元待ちのURL（タブを開いたときに読み込む）
    private var pendingRestoreURL: URL?
    /// 最後に読み込みを指示した／確定したURL（永続化用）
    private var lastKnownURL: URL?
    private var lastPersistedSignature = ""
    /// Webページの縦スクロール位置（上下バーの自動非表示用）
    @Published var scrollY: CGFloat = 0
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
    /// ロック中はタブを閉じられない（×誤タップ防止）
    @Published var isLocked = false
    /// ミュート中はページ内の音声・動画を無音にする
    @Published var isMuted = false
    /// ページズーム（1.0=標準）。PC向けレイアウトがはみ出す画面で縮小して収める
    @Published var pageZoom: Double = 1.0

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

    init(settings: BrowserSettings, id: UUID = UUID(), windowID: UUID = UUID(),
         dataStore: WKWebsiteDataStore = .default(),
         restoredURLString: String? = nil, restoredTitle: String = "",
         showingStartPage: Bool = true,
         isLocked: Bool = false, isMuted: Bool = false) {
        self.id = id
        self.windowID = windowID
        self.dataStore = dataStore
        self.settings = settings
        self.showingStartPage = showingStartPage
        self.pageTitle = restoredTitle
        self.isLocked = isLocked
        self.isMuted = isMuted
        if !showingStartPage, let restoredURLString,
           let url = URL(string: restoredURLString) {
            self.pendingRestoreURL = url
            self.lastKnownURL = url
            self.urlText = restoredURLString
        }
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
        config.websiteDataStore = dataStore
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
            webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                // プログラム的なスクロール（アンカー移動・高さ変化の補正等）ではバーを動かさない。
                // 毎フレームの再描画を避けるため、一定量動いたときだけ通知する。
                guard scrollView.isDragging || scrollView.isDecelerating else { return }
                let y = scrollView.contentOffset.y
                Task { @MainActor in
                    guard let self, abs(y - self.scrollY) >= 16 else { return }
                    self.scrollY = y
                }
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

    /// 永続化するURL（スタートページ表示中は保存しない）
    var persistedURLString: String? {
        if showingStartPage { return nil }
        if let url = webView.url ?? pendingRestoreURL ?? lastKnownURL {
            return url.absoluteString
        }
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("http") ? trimmed : nil
    }

    /// 復元待ちURLがあれば読み込む（起動時・タブ／ウィンドウ切替時）
    func loadPendingRestoreIfNeeded() {
        guard let url = pendingRestoreURL else { return }
        pendingRestoreURL = nil
        showingStartPage = false
        webView.load(URLRequest(url: url))
    }

    /// 保存すべき状態が変わっていたら、構成の保存を依頼する
    private func notifyStateIfChanged() {
        let signature = "\(showingStartPage)|\(persistedURLString ?? "")|\(pageTitle)"
        guard signature != lastPersistedSignature else { return }
        lastPersistedSignature = signature
        onStateChange?()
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
        // 音声・動画ファイルへの直接URLは、ネイティブプレイヤーで開くと
        // 保存導線が無いため、ダウンロードに回す（例: video.twimg.com の mp4）
        if let media = Self.directMedia(from: url) {
            showingStartPage = false
            downloadMedia(media)
            return
        }
        showingStartPage = false
        pendingRestoreURL = nil
        lastKnownURL = url
        webView.load(URLRequest(url: url))
        notifyStateIfChanged()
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
        notifyStateIfChanged()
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
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        } else if !webView.isLoading, webView.url != nil {
            // 復元読み込み中は保存済みタイトルを空で上書きしない
            pageTitle = ""
        }
        if let url = webView.url {
            lastKnownURL = url
        }
        // スタートページ表示中はURL欄を空のままにする（入力中の文字も上書きしない）
        if !showingStartPage, let url = webView.url {
            urlText = url.absoluteString
        }
        notifyStateIfChanged()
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
            elementsMessage = "この機能には「注入」ONが必要です。下部バーの「…」メニューで注入をONにしてから、もう一度押してください。"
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
                dataStore.httpCookieStore.getAllCookies { cookies in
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

    /// URLが音声・動画ファイルそのものなら、ダウンロード用PageMediaを返す。
    static func directMedia(from url: URL) -> PageMedia? {
        let ext = url.pathExtension.lowercased()
        let videoExts: Set<String> = ["mp4", "mov", "webm", "m4v"]
        let audioExts: Set<String> = ["mp3", "m4a", "aac", "ogg", "oga", "wav", "flac", "opus"]
        if videoExts.contains(ext) {
            return PageMedia(url: url.absoluteString, kind: "video",
                             mime: "video/\(ext)", duration: 0)
        }
        if audioExts.contains(ext) {
            return PageMedia(url: url.absoluteString, kind: "audio",
                             mime: "audio/\(ext)", duration: 0)
        }
        return nil
    }

    /// ページ内のメディアファイルへのリンクをダウンロードする。
    func downloadDirectMedia(_ url: URL) {
        guard let media = Self.directMedia(from: url) else { return }
        downloadMedia(media)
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
                        dataStore.httpCookieStore.getAllCookies { cookies in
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
                var (tempURL, response) = try await URLSession.shared.download(for: request)
                // CDNによってはCookie/Referer付きだと403になる（video.twimg.com等）。
                // その場合は素のリクエストで1回だけ再試行する。
                if let http = response as? HTTPURLResponse, http.statusCode == 403 {
                    var plain = URLRequest(url: url)
                    plain.setValue(settings.userAgentString, forHTTPHeaderField: "User-Agent")
                    plain.setValue("*/*", forHTTPHeaderField: "Accept")
                    (tempURL, response) = try await URLSession.shared.download(for: plain)
                }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(domain: "DevBrowser", code: http.statusCode,
                                  userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)（\(url.host ?? "")）"])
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

    // MARK: - ページズームと復帰回復

    func setPageZoom(_ zoom: Double) {
        pageZoom = min(3.0, max(0.25, zoom))
        webView.pageZoom = CGFloat(pageZoom)
    }

    /// ページ全体の幅が画面に収まるようズームを合わせる（Discord設定画面等）。
    func fitPageWidth() {
        let js = """
        (function(){
          var w = Math.max(document.documentElement.scrollWidth,
                           document.body ? document.body.scrollWidth : 0);
          return w + ':' + window.innerWidth;
        })()
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, let text = result as? String else { return }
                let parts = text.split(separator: ":").compactMap { Double($0) }
                guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return }
                // 現在のズーム込みの実幅から、収まる倍率を逆算する
                let contentWidth = parts[0] * self.pageZoom
                let viewportWidth = parts[1] * self.pageZoom
                if contentWidth > viewportWidth {
                    self.setPageZoom(self.pageZoom * viewportWidth / contentWidth)
                } else {
                    self.setPageZoom(1.0)
                }
            }
        }
    }

    /// バックグラウンドに入った時刻（短い切替では回復処理をしないため）
    var backgroundedAt: Date?

    /// 別アプリから戻ったときの単色画面対策。
    /// 前回版はJS応答があればスクロール微調整だけだったが、
    /// プロセスが生きていても描画（コンポジタ）だけ死んでいる場合があり直らなかった。
    /// 今回は「JS応答なし（1.2秒）」と「スナップショットが単色」のどちらかで再読み込みする。
    func recoverAfterResume() {
        guard !showingStartPage, webView.url != nil else { return }
        if let backgroundedAt, Date().timeIntervalSince(backgroundedAt) < 2 { return }
        backgroundedAt = nil
        var settled = false
        // プロセスが死んでいるとevaluateJavaScriptのコールバック自体が返らないことがある
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, !settled else { return }
            settled = true
            self.webView.reload()
        }
        webView.evaluateJavaScript("document.readyState") { [weak self] result, error in
            Task { @MainActor in
                guard let self, !settled else { return }
                if error != nil || result == nil {
                    settled = true
                    self.webView.reload()
                    return
                }
                // 描画だけ止まっている場合の再描画
                self.webView.isHidden = true
                self.webView.isHidden = false
                let offset = self.webView.scrollView.contentOffset
                self.webView.scrollView.setContentOffset(
                    CGPoint(x: offset.x, y: offset.y + 1), animated: false)
                self.webView.scrollView.setContentOffset(offset, animated: false)
                self.webView.setNeedsLayout()
                self.webView.layoutIfNeeded()
                // それでも単色なら再読み込み（読み込み中ページは対象外）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self, !settled, !self.isLoading else { return }
                    self.webView.takeSnapshot(with: nil) { image, _ in
                        Task { @MainActor in
                            guard !settled, let image else { return }
                            if Self.isUniformColor(image) {
                                settled = true
                                self.webView.reload()
                            } else {
                                settled = true
                            }
                        }
                    }
                }
            }
        }
    }

    /// 画像がほぼ単色かどうか（16x16に縮小して色のばらつきを見る）
    private static func isUniformColor(_ image: UIImage) -> Bool {
        let size = CGSize(width: 16, height: 16)
        let renderer = UIGraphicsImageRenderer(size: size)
        let small = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = small.cgImage,
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return false }
        let bytesPerPixel = cgImage.bitsPerPixel / 8
        guard bytesPerPixel >= 3 else { return false }
        let total = cgImage.width * cgImage.height
        var minSum = Int.max
        var maxSum = Int.min
        for i in 0..<total {
            let offset = i * bytesPerPixel
            let sum = Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2])
            minSum = min(minSum, sum)
            maxSum = max(maxSum, sum)
        }
        return maxSum - minSum < 24
    }

    // MARK: - ミュートと履歴

    func setMuted(_ muted: Bool) {
        isMuted = muted
        applyMute()
    }

    /// ページ内の全メディアをミュート／解除する。
    /// 後から追加されるメディアにも効くよう、ミュート中は監視タイマーを回す。
    func applyMute() {
        // muted=true にすると、サイト側が「音声付きで再生しますか？」と確認を出したり
        // 勝手に解除したりするため、mutedは触らず音量0で無音にする。
        let js = isMuted ? """
        (function(){
          function silence(m){
            if (!m.__dbSilencedByUs) {
              m.__dbPrevVolume = m.volume;
              m.__dbPrevMuted = m.muted;
              m.__dbSilencedByUs = true;
              m.addEventListener('play', function(){
                if (m.__dbSilencedByUs) { m.volume = 0; }
              }, true);
              m.addEventListener('volumechange', function(){
                if (m.__dbSilencedByUs && m.volume !== 0) { m.volume = 0; }
              }, true);
            }
            if (m.muted) { m.muted = false; }
            if (m.volume !== 0) { m.volume = 0; }
          }
          function silenceAll(){
            document.querySelectorAll('audio, video').forEach(silence);
          }
          silenceAll();
          if (window.__dbMuteTimer) clearInterval(window.__dbMuteTimer);
          window.__dbMuteTimer = setInterval(silenceAll, 500);
          return 'silenced';
        })()
        """ : """
        (function(){
          if (window.__dbMuteTimer) { clearInterval(window.__dbMuteTimer); window.__dbMuteTimer = null; }
          document.querySelectorAll('audio, video').forEach(function(m){
            if (m.__dbSilencedByUs) {
              m.__dbSilencedByUs = false;
              m.volume = (typeof m.__dbPrevVolume === 'number' && m.__dbPrevVolume > 0)
                ? m.__dbPrevVolume : 1;
              m.muted = !!m.__dbPrevMuted;
            }
          });
          return 'restored';
        })()
        """
        webView.evaluateJavaScript(js)
    }

    /// 読み込み完了時: ミュート再適用と履歴記録
    func handleDidFinish() {
        if isMuted { applyMute() }
        if let url = webView.url, !showingStartPage {
            onNavigate?(url, pageTitle.isEmpty ? (webView.title ?? "") : pageTitle)
        }
    }

    // MARK: - 連打（オートクリック）

    @Published var autoClickRunning = false
    @Published var autoClickCount = 0
    @Published var autoClickMessage: String? = nil
    private var autoClickPollTask: Task<Void, Never>? = nil

    /// セレクタの要素を一定間隔でクリックし続ける。maxCount=0 は無制限。
    /// ページ遷移するとJS側のタイマーは消える（その場合は自動で停止扱い）。
    func startAutoClick(selector: String, intervalMs: Int, maxCount: Int, burst: Int = 1) {
        let sel = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sel.isEmpty else {
            autoClickMessage = "対象のセレクタを入れてください。要素タブで選んだ要素も使えます。"
            return
        }
        let selJSON = (try? JSONSerialization.data(withJSONObject: [sel]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let js = """
        (function(){
          if (window.__dbAC && window.__dbAC.timer) clearInterval(window.__dbAC.timer);
          var sel = \(selJSON)[0];
          var first = null;
          try { first = document.querySelector(sel); } catch(e) { return 'bad-selector'; }
          if (!first) return 'not-found';
          window.__dbAC = { count: 0, timer: null };
          function tap(){
            var el = null;
            try { el = document.querySelector(sel); } catch(e) {}
            if (!el) return;
            var r = el.getBoundingClientRect();
            var x = r.left + r.width / 2, y = r.top + r.height / 2;
            var opts = { bubbles: true, cancelable: true, clientX: x, clientY: y,
                         pointerId: 1, pointerType: 'touch', isPrimary: true };
            try { el.dispatchEvent(new PointerEvent('pointerdown', opts)); } catch(e) {}
            try { el.dispatchEvent(new MouseEvent('mousedown', opts)); } catch(e) {}
            try { el.dispatchEvent(new PointerEvent('pointerup', opts)); } catch(e) {}
            try { el.dispatchEvent(new MouseEvent('mouseup', opts)); } catch(e) {}
            el.click();
            window.__dbAC.count++;
            if (\(maxCount) > 0 && window.__dbAC.count >= \(maxCount)) {
              clearInterval(window.__dbAC.timer);
              window.__dbAC.timer = null;
            }
          }
          function burstTap(){
            for (var i = 0; i < \(burst); i++) {
              if (\(maxCount) > 0 && window.__dbAC.count >= \(maxCount)) break;
              tap();
            }
          }
          burstTap();
          if (window.__dbAC.count < \(maxCount) || \(maxCount) === 0) {
            window.__dbAC.timer = setInterval(burstTap, \(intervalMs));
          }
          return 'started';
        })()
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                switch result as? String {
                case "started":
                    self.autoClickRunning = true
                    self.autoClickCount = 0
                    self.autoClickMessage = nil
                    self.pollAutoClick()
                case "not-found":
                    self.autoClickMessage = "そのセレクタの要素が見つかりません。表示中のページにあるか確かめてください。"
                case "bad-selector":
                    self.autoClickMessage = "セレクタの書き方が正しくありません（例: button.submit、#like）。"
                default:
                    self.autoClickMessage = "連打を開始できませんでした。ページを再読み込みしてから試してください。"
                }
            }
        }
    }

    func stopAutoClick() {
        webView.evaluateJavaScript(
            "if (window.__dbAC && window.__dbAC.timer) { clearInterval(window.__dbAC.timer); window.__dbAC.timer = null; } 'stopped'")
        autoClickRunning = false
        autoClickPollTask?.cancel()
        autoClickPollTask = nil
    }

    private func pollAutoClick() {
        autoClickPollTask?.cancel()
        autoClickPollTask = Task { @MainActor in
            while !Task.isCancelled, autoClickRunning {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                let state: String = await withCheckedContinuation { continuation in
                    webView.evaluateJavaScript(
                        "window.__dbAC ? (window.__dbAC.count + ':' + (window.__dbAC.timer ? 'run' : 'done')) : 'gone'"
                    ) { result, _ in
                        continuation.resume(returning: result as? String ?? "gone")
                    }
                }
                if state == "gone" {
                    autoClickRunning = false
                    autoClickMessage = "ページが変わったため連打を止めました（\(autoClickCount)回）。"
                    return
                }
                let parts = state.split(separator: ":")
                if let first = parts.first, let count = Int(first) {
                    autoClickCount = count
                }
                if parts.count > 1, parts[1] == "done" {
                    autoClickRunning = false
                    autoClickMessage = "\(autoClickCount)回クリックして終わりました。"
                    return
                }
            }
        }
    }

    // MARK: - Cookie

    func fetchCookies() {
        dataStore.httpCookieStore.getAllCookies { [weak self] all in
            Task { @MainActor in
                self?.cookies = all.sorted { ($0.domain, $0.name) < ($1.domain, $1.name) }
            }
        }
    }

    func deleteCookie(_ cookie: HTTPCookie) {
        dataStore.httpCookieStore.delete(cookie) { [weak self] in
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
        dataStore.removeData(ofTypes: types, modifiedSince: Date.distantPast) { [weak self] in
            Task { @MainActor in
                self?.dataMessage = "\(labels.joined(separator: "と"))を削除しました"
                self?.fetchCookies()
            }
        }
    }
}
