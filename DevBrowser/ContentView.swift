import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var tabs = TabsModel()
    /// ツールパネルは初期状態で閉じておき、Web表示範囲を広く取る（開閉は保存される）
    @AppStorage("devbrowser_show_tools") private var showTools = false
    /// 前回使ったツールを覚えておく（開くたびに選び直さない）
    @AppStorage("devbrowser_tool_tab") private var toolTab = 0
    @AppStorage("devbrowser_tool_height") private var toolHeight: Double = 300
    @State private var dragStartHeight: Double? = nil
    @FocusState private var urlFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 上下バーを隠してWeb表示を全画面にしているかどうか
    @State private var chromeHidden = false
    @State private var scrollAnchorY: CGFloat = 0
    @State private var showRenameWindow = false
    @State private var renameText = ""
    @State private var showCloseWindowConfirm = false
    @State private var showHistory = false
    @State private var showBookmarks = false
    @Environment(\.scenePhase) private var scenePhase

    private let toolTabs = ["コンソール", "要素", "Network", "Cookie", "データ", "連打"]

    /// 表示中のタブ
    private var model: BrowserModel {
        tabs.activeTab
    }

    private var userAgentLabel: String {
        switch tabs.settings.userAgentKind {
        case "mac": return "UA: Mac"
        case "ipad": return "UA: iPad"
        default: return "UA: iPhone"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !chromeHidden {
                Group {
                    topBar
                    tabBar
                }
                .transition(.move(edge: .top).combined(with: .opacity))

                // アドレス入力と読み込みの失敗は、直し方と一緒にその場に出す
                if let message = model.addressMessage ?? model.loadErrorMessage {
                    HStack(alignment: .firstTextBaseline, spacing: DBSpace.s) {
                        DBMessage(text: message, kind: .error)
                        if model.loadErrorMessage != nil {
                            Button("再読み込み") {
                                model.reload()
                            }
                            .font(.caption)
                            .fontWeight(.semibold)
                            .frame(minHeight: 44)
                            .buttonStyle(.dbPressable)
                        }
                    }
                    .padding(.horizontal, DBSpace.l)
                    .transition(.opacity)
                }

                if let message = model.bookmarkMessage {
                    HStack(spacing: DBSpace.s) {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(Color.dbAccent)
                        Text(message)
                            .font(.caption)
                            .fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.horizontal, DBSpace.l)
                    .padding(.vertical, DBSpace.s)
                    .transition(.opacity)
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2))
                        model.bookmarkMessage = nil
                    }
                }

                if model.isLoading {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .tint(.dbAccent)
                        .transition(.opacity)
                }
            }

            ZStack(alignment: .bottomTrailing) {
                WebViewContainer(model: model)
                    .id(model.id)
                if model.showingStartPage {
                    StartPageView(model: model)
                        .transition(.opacity)
                }
                if chromeHidden {
                    // バーを隠している間も、タップ1回で戻せる小さなボタンを残す
                    Button {
                        dbAnimate {
                            chromeHidden = false
                        }
                        scrollAnchorY = model.scrollY
                    } label: {
                        Label("\(tabs.tabs.count)", systemImage: "chevron.up")
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.semibold)
                            .padding(.horizontal, DBSpace.m)
                            .frame(minHeight: 44)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(Color.dbHairline.opacity(0.6), lineWidth: 0.5)
                            }
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.dbPressable)
                    .padding(.trailing, DBSpace.m)
                    .padding(.bottom, DBSpace.m)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityLabel("上下のバーを表示する")
                }
            }

            if showTools && !chromeHidden {
                toolsPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !chromeHidden {
                Group {
                    DBHairline()
                    bottomBar
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(.dbAccent)
        .background(Color(.systemBackground))
        .dbSpringAnimation(.dbSpringPanel, value: chromeHidden)
        .dbSpringAnimation(.dbSpringPanel, value: showTools)
        .dbSpringAnimation(value: model.showingStartPage)
        .dbSpringAnimation(value: model.isLoading)
        .onChange(of: model.scrollY) { _, newY in
            updateChromeVisibility(scrollY: newY)
        }
        .onChange(of: tabs.activeTabID) { _, _ in
            DBHaptics.selection()
            chromeHidden = false
            scrollAnchorY = model.scrollY
        }
        .onChange(of: tabs.activeWindowID) { _, _ in
            DBHaptics.selection()
            chromeHidden = false
            scrollAnchorY = model.scrollY
        }
        .onChange(of: toolTab) { _, _ in
            DBHaptics.selection()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                model.backgroundedAt = Date()
            } else if phase == .active {
                model.recoverAfterResume()
            }
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarksView(tabs: tabs) { entry, newTab in
                showBookmarks = false
                if newTab { tabs.addTab() }
                tabs.activeTab.loadURL(entry.urlString)
            }
        }
        .sheet(isPresented: $showHistory) {
            HistoryView(tabs: tabs) { entry, newTab in
                showHistory = false
                if newTab { tabs.addTab() }
                tabs.activeTab.loadURL(entry.urlString)
            }
        }
        .alert("ウィンドウ名を変更", isPresented: $showRenameWindow) {
            TextField("ウィンドウ名", text: $renameText)
            Button("保存") {
                tabs.renameActiveWindow(renameText)
                DBHaptics.success()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("タブバーの左端に表示される名前です。")
        }
        .confirmationDialog(
            "「\(tabs.activeWindow.name)」を閉じますか？",
            isPresented: $showCloseWindowConfirm,
            titleVisibility: .visible
        ) {
            Button("ウィンドウを閉じる", role: .destructive) {
                DBHaptics.warning()
                tabs.closeWindow(tabs.activeWindow)
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("このウィンドウのタブと、このウィンドウ専用のCookie・キャッシュ等の保存データが削除されます。")
        }
        .fullScreenCover(isPresented: Binding(
            get: { model.popupWebView != nil },
            set: { if !$0 { model.closePopup() } }
        )) {
            if let popup = model.popupWebView {
                VStack(spacing: 0) {
                    HStack {
                        Label("ポップアップ", systemImage: "rectangle.on.rectangle")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Spacer()
                        Button("閉じる") {
                            model.closePopup()
                        }
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                        .buttonStyle(.dbPressable)
                    }
                    .padding(.horizontal, DBSpace.l)
                    DBHairline()
                    PopupWebView(webView: popup)
                }
            }
        }
    }

    /// 下へスクロールしたら上下バーを隠し、上へ戻したら表示する。
    /// スタートページ・ツール表示中・URL入力中は隠さない。
    private func updateChromeVisibility(scrollY: CGFloat) {
        guard !model.showingStartPage, !showTools, !urlFocused else {
            scrollAnchorY = scrollY
            return
        }
        if scrollY < 40 {
            if chromeHidden {
                dbAnimate { chromeHidden = false }
            }
            scrollAnchorY = scrollY
        } else if !chromeHidden, scrollY - scrollAnchorY > 32, scrollY > 90 {
            dbAnimate { chromeHidden = true }
            scrollAnchorY = scrollY
        } else if chromeHidden, scrollAnchorY - scrollY > 32 {
            dbAnimate { chromeHidden = false }
            scrollAnchorY = scrollY
        } else if abs(scrollY - scrollAnchorY) > 32 {
            scrollAnchorY = scrollY
        }
    }

    /// Reduce Motion時はアニメーションなしで切り替える
    private func dbAnimate(_ changes: () -> Void) {
        if reduceMotion {
            changes()
        } else {
            withAnimation(.dbSpringPanel, changes)
        }
    }

    // MARK: - 上部（URLバー）

    private var topBar: some View {
        HStack(spacing: DBSpace.xs) {
            HStack(spacing: DBSpace.s) {
                Image(systemName: model.urlText.hasPrefix("https") ? "lock.fill" : "globe")
                    .font(.caption)
                    .foregroundStyle(model.urlText.hasPrefix("https") ? Color.dbAccent : Color.secondary)
                    .accessibilityHidden(true)
                TextField("URLまたは検索語（例: example.com）", text: Binding(
                    get: { model.urlText },
                    set: { model.urlText = $0 }
                ))
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($urlFocused)
                    .onSubmit {
                        model.loadAddress()
                        urlFocused = false
                    }
                if urlFocused && !model.urlText.isEmpty {
                    Button {
                        model.urlText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dbPressable)
                    .accessibilityLabel("アドレスを消去")
                }
            }
            .padding(.leading, DBSpace.m)
            .padding(.trailing, urlFocused && !model.urlText.isEmpty ? 0 : DBSpace.m)
            .frame(minHeight: 44)
            .dbCard(radius: DBRadius.m)
            .overlay {
                RoundedRectangle(cornerRadius: DBRadius.m, style: .continuous)
                    .strokeBorder(urlFocused ? Color.dbAccent : Color.clear, lineWidth: 1.5)
            }
            .dbSpringAnimation(.dbSpringQuick, value: urlFocused)

            if model.isLoading {
                DBIconButton(icon: "xmark", label: "読み込みを中止") {
                    model.stop()
                }
            } else {
                DBIconButton(icon: "arrow.clockwise", label: "ページを再読み込み") {
                    model.reload()
                }
            }
        }
        .padding(.horizontal, DBSpace.s)
        .padding(.top, DBSpace.xs)
        .padding(.bottom, DBSpace.xs)
    }

    // MARK: - タブバー（左端にウィンドウ切替）

    private var tabBar: some View {
        HStack(spacing: 4) {
            windowMenu
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs.tabs) { tab in
                        HStack(spacing: 2) {
                            if tab.isMuted {
                                Image(systemName: "speaker.slash.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("ミュート中")
                            }
                            Text(tab.tabTitle)
                                .font(.caption)
                                .fontWeight(tab.id == tabs.activeTabID ? .semibold : .regular)
                                .lineLimit(1)
                                .frame(maxWidth: 110, alignment: .leading)
                            if tab.isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(Color.dbAccent)
                                    .frame(width: 32, height: 36)
                                    .contentShape(Rectangle())
                                    .accessibilityLabel("ロック中（長押しで解除）")
                            } else {
                                Button {
                                    tabs.closeTab(tab)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 32, height: 36)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("タブを閉じる")
                            }
                        }
                        .padding(.leading, DBSpace.m)
                        .padding(.trailing, DBSpace.xs)
                        .frame(height: 36)
                        .foregroundStyle(tab.id == tabs.activeTabID ? Color.primary : Color.secondary)
                        .background {
                            if tab.id == tabs.activeTabID {
                                RoundedRectangle(cornerRadius: DBRadius.s, style: .continuous)
                                    .fill(Color.dbSurface)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: DBRadius.s, style: .continuous)
                                            .strokeBorder(Color.dbHairline.opacity(0.55), lineWidth: 0.5)
                                    }
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if tab.id == tabs.activeTabID {
                                Capsule()
                                    .fill(Color.dbAccent)
                                    .frame(height: 2)
                                    .padding(.horizontal, DBSpace.m)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            tabs.activate(tab)
                        }
                        .contextMenu {
                            Button {
                                tabs.toggleLock(tab)
                            } label: {
                                Label(tab.isLocked ? "ロックを解除" : "タブをロック",
                                      systemImage: tab.isLocked ? "lock.open" : "lock")
                            }
                            Button {
                                tabs.toggleMute(tab)
                            } label: {
                                Label(tab.isMuted ? "ミュートを解除" : "タブをミュート",
                                      systemImage: tab.isMuted ? "speaker.wave.2" : "speaker.slash")
                            }
                            if !tab.isLocked {
                                Button(role: .destructive) {
                                    tabs.closeTab(tab)
                                } label: {
                                    Label("タブを閉じる", systemImage: "xmark")
                                }
                            }
                        }
                    }
                    Button {
                        tabs.addTab()
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline)
                            .frame(width: 44, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dbPressable)
                    .accessibilityLabel("新しいタブを開く")
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, DBSpace.s)
        .padding(.bottom, DBSpace.xs)
        .dbSpringAnimation(.dbSpringQuick, value: tabs.activeTabID)
        .dbSpringAnimation(.dbSpringQuick, value: tabs.tabs.count)
    }

    /// ウィンドウの切替・追加・名前変更・削除。
    /// ウィンドウごとにCookie・キャッシュ等のサイトデータが分かれる。
    private var windowMenu: some View {
        Menu {
            ForEach(tabs.windows) { window in
                Button {
                    tabs.activateWindow(window)
                } label: {
                    if window.id == tabs.activeWindowID {
                        Label("\(window.name)（タブ\(window.tabs.count)枚）", systemImage: "checkmark")
                    } else {
                        Text("\(window.name)（タブ\(window.tabs.count)枚）")
                    }
                }
            }
            Divider()
            Button {
                tabs.addWindow()
            } label: {
                Label("新しいウィンドウ", systemImage: "plus.rectangle.on.rectangle")
            }
            Button {
                renameText = tabs.activeWindow.name
                // メニューが閉じてから提示する（提示の取りこぼし防止）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    showRenameWindow = true
                }
            } label: {
                Label("ウィンドウ名を変更", systemImage: "pencil")
            }
            Button(role: .destructive) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    showCloseWindowConfirm = true
                }
            } label: {
                Label("このウィンドウを閉じる", systemImage: "trash")
            }
            // 最初のウィンドウ（従来の共通ストア）は既存データ保護のため閉じられない
            .disabled(tabs.windows.count <= 1 || tabs.activeWindow.usesDefaultDataStore)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.caption)
                Text(tabs.activeWindow.name)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .frame(maxWidth: 84, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .padding(.horizontal, DBSpace.s)
            .frame(height: 36)
            .dbCard(radius: DBRadius.s)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("ウィンドウを切り替える（現在: \(tabs.activeWindow.name)）")
    }

    // MARK: - ツールパネル

    private var toolsPanel: some View {
        VStack(spacing: 0) {
            // ドラッグでツールパネルの高さを変える（保存される）
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 40, height: 5)
                .frame(maxWidth: .infinity, minHeight: 16)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if dragStartHeight == nil { dragStartHeight = toolHeight }
                            let base = dragStartHeight ?? toolHeight
                            toolHeight = min(560, max(180, base - value.translation.height))
                        }
                        .onEnded { _ in dragStartHeight = nil }
                )
                .accessibilityLabel("ツールパネルの高さ")
            DBHairline()
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Picker("ツール", selection: $toolTab) {
                        ForEach(toolTabs.indices, id: \.self) { index in
                            Text(toolTabs[index]).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    DBIconButton(icon: "xmark.circle.fill", label: "ツールパネルを閉じる") {
                        dbAnimate {
                            showTools = false
                        }
                    }
                }
                .padding(.horizontal, DBSpace.s)
                .padding(.vertical, DBSpace.xs)

                Group {
                    switch toolTab {
                    case 0:
                        ConsoleToolView(model: model)
                    case 1:
                        ElementsToolView(model: model)
                    case 2:
                        NetworkToolView(model: model)
                    case 3:
                        CookiesToolView(model: model)
                    case 4:
                        DataToolView(model: model)
                    default:
                        AutoClickToolView(model: model)
                    }
                }
                .id(model.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .dbSpringAnimation(.dbSpringQuick, value: toolTab)
            }
            .frame(height: dynamicTypeSize.isAccessibilitySize ? max(toolHeight, 380) : toolHeight)
        }
    }

    // MARK: - 下部バー（アイコン中心に集約し、設定類は「…」メニューへ）

    private var bottomBar: some View {
        HStack(spacing: 0) {
            DBIconButton(icon: "chevron.backward", label: "前のページへ戻る",
                         disabled: !model.canGoBack) {
                model.goBack()
            }
            DBIconButton(icon: "chevron.forward", label: "次のページへ進む",
                         disabled: !model.canGoForward) {
                model.goForward()
            }
            DBIconButton(icon: model.showingStartPage ? "house.fill" : "house",
                         label: "スタートページへ戻る",
                         isActive: model.showingStartPage) {
                model.goHome()
            }
            DBIconButton(icon: "plus.square.on.square", label: "新しいタブを開く") {
                tabs.addTab()
            }

            Spacer()

            DBIconButton(icon: "clock.arrow.circlepath", label: "履歴を開く") {
                showHistory = true
            }
            DBIconButton(icon: showTools ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver",
                         label: showTools ? "ツールパネルを閉じる" : "ツールパネルを開く",
                         isActive: showTools) {
                dbAnimate {
                    showTools.toggle()
                }
            }

            Menu {
                Picker("ユーザーエージェント", selection: Binding(
                    get: { tabs.settings.userAgentKind },
                    set: { tabs.settings.userAgentKind = $0 }
                )) {
                    Text("iPhone（標準）").tag("iphone")
                    Text("Mac（PC表示）").tag("mac")
                    Text("iPad").tag("ipad")
                }
                Button {
                    tabs.settings.injectionEnabled.toggle()
                } label: {
                    Label(tabs.settings.injectionEnabled ? "注入OFFにする" : "注入ONにする",
                          systemImage: tabs.settings.injectionEnabled ? "syringe.fill" : "syringe")
                }
                Divider()
                Button {
                    showBookmarks = true
                } label: {
                    Label("ブックマーク", systemImage: "bookmark")
                }
                Button {
                    if let url = model.webView.url, !model.showingStartPage {
                        let added = tabs.addBookmark(urlString: url.absoluteString,
                                                     title: model.pageTitle)
                        model.bookmarkMessage = added
                            ? "ブックマークに追加しました" : "既にブックマーク済みです"
                    }
                } label: {
                    Label("このページをブックマーク", systemImage: "bookmark.fill")
                }
                .disabled(model.showingStartPage)
                Divider()
                Button {
                    model.fitPageWidth()
                } label: {
                    Label("画面幅に合わせる", systemImage: "arrow.left.and.right")
                }
                Button {
                    model.setPageZoom(model.pageZoom + 0.1)
                } label: {
                    Label("拡大（現在\(Int((model.pageZoom * 100).rounded()))%）",
                          systemImage: "plus.magnifyingglass")
                }
                Button {
                    model.setPageZoom(model.pageZoom - 0.1)
                } label: {
                    Label("縮小", systemImage: "minus.magnifyingglass")
                }
                if model.pageZoom != 1.0 {
                    Button {
                        model.setPageZoom(1.0)
                    } label: {
                        Label("ズームを標準に戻す", systemImage: "1.magnifyingglass")
                    }
                }
                Divider()
                Button {
                    tabs.addWindow()
                } label: {
                    Label("新しいウィンドウ", systemImage: "plus.rectangle.on.rectangle")
                }
                Button {
                    dbAnimate {
                        chromeHidden = true
                    }
                    scrollAnchorY = model.scrollY
                } label: {
                    Label("上下のバーを隠す", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .disabled(model.showingStartPage)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("その他の操作（現在: \(userAgentLabel)、注入\(tabs.settings.injectionEnabled ? "ON" : "OFF")）")
        }
        .padding(.horizontal, DBSpace.xs)
        // 下部バーの余白を左右に払うと隣のタブへ（タブバーを開かずに切り替える）
        .simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
                    switchTab(offset: value.translation.width < 0 ? 1 : -1)
                }
        )
    }

    /// 隣のタブへ切り替える（端では何もしない）
    private func switchTab(offset: Int) {
        guard let index = tabs.tabs.firstIndex(where: { $0.id == tabs.activeTabID }) else { return }
        let next = index + offset
        guard tabs.tabs.indices.contains(next) else { return }
        tabs.activate(tabs.tabs[next])
    }
}

/// 起動時・新規タブ時のスタートページ
struct StartPageView: View {
    @ObservedObject var model: BrowserModel

    private let shortcuts: [(name: String, url: String, icon: String)] = [
        ("X", "https://x.com", "at"),
        ("Google", "https://www.google.com", "magnifyingglass"),
        ("GitHub", "https://github.com", "chevron.left.forwardslash.chevron.right"),
        ("YouTube", "https://www.youtube.com", "play.rectangle.fill"),
        ("Wikipedia", "https://ja.wikipedia.org", "book.closed"),
        ("ChatGPT", "https://chatgpt.com", "sparkles"),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: DBSpace.xl) {
                VStack(spacing: DBSpace.m) {
                    // 署名：コンソールのプロンプト記号
                    HStack(alignment: .firstTextBaseline, spacing: DBSpace.xs) {
                        Text(">")
                            .font(.system(.largeTitle, design: .monospaced))
                            .fontWeight(.bold)
                            .foregroundStyle(Color.dbAccent)
                        Rectangle()
                            .fill(Color.dbAccent)
                            .frame(width: 18, height: 3)
                            .offset(y: -2)
                    }
                    .accessibilityHidden(true)
                    Text("Devブラウザ")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("URLか検索語を入力するか、ショートカットから開く")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 48)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                          spacing: DBSpace.m) {
                    ForEach(shortcuts, id: \.name) { shortcut in
                        Button {
                            model.loadURL(shortcut.url)
                        } label: {
                            VStack(spacing: DBSpace.s) {
                                Image(systemName: shortcut.icon)
                                    .font(.title2)
                                    .fontWeight(.light)
                                    .foregroundStyle(Color.dbAccent)
                                Text(shortcut.name)
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(.primary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 84)
                            .dbCard(radius: DBRadius.l)
                            .contentShape(RoundedRectangle(cornerRadius: DBRadius.l, style: .continuous))
                        }
                        .buttonStyle(.dbPressable)
                    }
                }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, DBSpace.l)
            .padding(.bottom, DBSpace.xl)
        }
        .background(Color(.systemBackground))
    }
}


// MARK: - 履歴

struct HistoryView: View {
    @ObservedObject var tabs: TabsModel
    var onOpen: (HistoryEntry, Bool) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var visible: [HistoryEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return tabs.history }
        return tabs.history.filter {
            $0.title.lowercased().contains(q) || $0.urlString.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if tabs.history.isEmpty {
                    DBEmptyState(icon: "clock.arrow.circlepath",
                                 message: "まだ履歴がありません。ページを開くとここに残ります。")
                } else {
                    List {
                        ForEach(visible) { entry in
                            Button {
                                onOpen(entry, false)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Text(entry.urlString)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .foregroundStyle(.secondary)
                                    Text(entry.visitedAt.formatted(date: .abbreviated,
                                                                   time: .shortened))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    tabs.deleteHistory(entry)
                                } label: {
                                    Label("削除", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    onOpen(entry, true)
                                } label: {
                                    Label("新しいタブで開く", systemImage: "plus.square.on.square")
                                }
                                Button {
                                    UIPasteboard.general.string = entry.urlString
                                } label: {
                                    Label("URLをコピー", systemImage: "doc.on.doc")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("履歴")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "タイトル・URLで探す")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !tabs.history.isEmpty {
                        Button("すべて消去", role: .destructive) {
                            tabs.clearHistory()
                        }
                        .frame(minHeight: 44)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                        .frame(minHeight: 44)
                }
            }
        }
    }
}


// MARK: - ブックマーク

struct BookmarksView: View {
    @ObservedObject var tabs: TabsModel
    var onOpen: (BookmarkEntry, Bool) -> Void
    @State private var query = ""
    @State private var renameTarget: BookmarkEntry?
    @State private var renameText = ""
    @Environment(\.dismiss) private var dismiss

    private var visible: [BookmarkEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return tabs.bookmarks }
        return tabs.bookmarks.filter {
            $0.title.lowercased().contains(q) || $0.urlString.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if tabs.bookmarks.isEmpty {
                    DBEmptyState(icon: "bookmark",
                                 message: "まだブックマークがありません。リンクを長押しするか、メニューの「このページをブックマーク」で追加できます。")
                } else {
                    List {
                        ForEach(visible) { entry in
                            Button {
                                onOpen(entry, false)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Text(entry.urlString)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    tabs.removeBookmark(entry)
                                } label: {
                                    Label("削除", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    onOpen(entry, true)
                                } label: {
                                    Label("新しいタブで開く", systemImage: "plus.square.on.square")
                                }
                                Button {
                                    renameText = entry.title
                                    renameTarget = entry
                                } label: {
                                    Label("名前を変更", systemImage: "pencil")
                                }
                                Button {
                                    UIPasteboard.general.string = entry.urlString
                                } label: {
                                    Label("URLをコピー", systemImage: "doc.on.doc")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("ブックマーク")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "名前・URLで探す")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                        .frame(minHeight: 44)
                }
            }
            .alert("名前を変更", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
                TextField("名前", text: $renameText)
                Button("保存") {
                    if let target = renameTarget {
                        tabs.renameBookmark(target, title: renameText)
                    }
                    renameTarget = nil
                }
                Button("キャンセル", role: .cancel) { renameTarget = nil }
            }
        }
    }
}
