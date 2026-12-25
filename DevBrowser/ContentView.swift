import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var tabs = TabsModel()
    /// ツールパネルは初期状態で閉じておき、Web表示範囲を広く取る（開閉は保存される）
    @AppStorage("devbrowser_show_tools") private var showTools = false
    @State private var toolTab = 0
    @AppStorage("devbrowser_tool_height") private var toolHeight: Double = 300
    @State private var dragStartHeight: Double? = nil
    @FocusState private var urlFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 上下バーを隠してWeb表示を全画面にしているかどうか
    @State private var chromeHidden = false
    @State private var scrollAnchorY: CGFloat = 0
    @State private var showRenameWindow = false
    @State private var renameText = ""
    @State private var showCloseWindowConfirm = false

    private let toolTabs = ["コンソール", "要素", "Network", "Cookie", "データ"]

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
                topBar
                tabBar

                // アドレス入力と読み込みの失敗は、直し方と一緒にその場に出す
                if let message = model.addressMessage ?? model.loadErrorMessage {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if model.loadErrorMessage != nil {
                            Button("再読み込み") {
                                model.reload()
                            }
                            .font(.caption)
                            .frame(minHeight: 44)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if model.isLoading {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                }
            }

            ZStack(alignment: .bottomTrailing) {
                WebViewContainer(model: model)
                    .id(model.id)
                if model.showingStartPage {
                    StartPageView(model: model)
                }
                if chromeHidden {
                    // バーを隠している間も、タップ1回で戻せる小さなボタンを残す
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            chromeHidden = false
                        }
                        scrollAnchorY = model.scrollY
                    } label: {
                        Label("\(tabs.tabs.count)", systemImage: "chevron.up")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(.ultraThinMaterial, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .padding(.trailing, 12)
                    .padding(.bottom, 12)
                    .accessibilityLabel("上下のバーを表示する")
                }
            }

            if showTools && !chromeHidden {
                toolsPanel
            }

            if !chromeHidden {
                Divider()
                bottomBar
            }
        }
        .onChange(of: model.scrollY) { _, newY in
            updateChromeVisibility(scrollY: newY)
        }
        .onChange(of: tabs.activeTabID) { _, _ in
            chromeHidden = false
            scrollAnchorY = model.scrollY
        }
        .onChange(of: tabs.activeWindowID) { _, _ in
            chromeHidden = false
            scrollAnchorY = model.scrollY
        }
        .alert("ウィンドウ名を変更", isPresented: $showRenameWindow) {
            TextField("ウィンドウ名", text: $renameText)
            Button("保存") {
                tabs.renameActiveWindow(renameText)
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
                        .frame(minHeight: 44)
                    }
                    .padding(.horizontal, 12)
                    Divider()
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
                withAnimation(.easeOut(duration: 0.2)) { chromeHidden = false }
            }
            scrollAnchorY = scrollY
        } else if !chromeHidden, scrollY - scrollAnchorY > 32, scrollY > 90 {
            withAnimation(.easeOut(duration: 0.2)) { chromeHidden = true }
            scrollAnchorY = scrollY
        } else if chromeHidden, scrollAnchorY - scrollY > 32 {
            withAnimation(.easeOut(duration: 0.2)) { chromeHidden = false }
            scrollAnchorY = scrollY
        } else if abs(scrollY - scrollAnchorY) > 32 {
            scrollAnchorY = scrollY
        }
    }

    // MARK: - 上部（URLバー）

    private var topBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: model.urlText.hasPrefix("https") ? "lock.fill" : "globe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("アドレスを消去")
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, urlFocused && !model.urlText.isEmpty ? 0 : 10)
            .frame(minHeight: 40)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if model.isLoading {
                Button {
                    model.stop()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("読み込みを中止")
            } else {
                Button {
                    model.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("ページを再読み込み")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    // MARK: - タブバー（左端にウィンドウ切替）

    private var tabBar: some View {
        HStack(spacing: 4) {
            windowMenu
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs.tabs) { tab in
                        HStack(spacing: 2) {
                            Text(tab.tabTitle)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(maxWidth: 110, alignment: .leading)
                            Button {
                                tabs.closeTab(tab)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .frame(width: 24, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("タブを閉じる")
                        }
                        .padding(.leading, 9)
                        .padding(.trailing, 2)
                        .frame(height: 30)
                        .background(tab.id == tabs.activeTabID
                                    ? Color.accentColor.opacity(0.18)
                                    : Color(.secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .onTapGesture {
                            tabs.activate(tab)
                        }
                    }
                    Button {
                        tabs.addTab()
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("新しいタブを開く")
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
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
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 8))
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
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Picker("ツール", selection: $toolTab) {
                        ForEach(toolTabs.indices, id: \.self) { index in
                            Text(toolTabs[index]).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            showTools = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("ツールパネルを閉じる")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)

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
                    default:
                        DataToolView(model: model)
                    }
                }
                .id(model.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: dynamicTypeSize.isAccessibilitySize ? max(toolHeight, 380) : toolHeight)
        }
    }

    // MARK: - 下部バー（アイコン中心に集約し、設定類は「…」メニューへ）

    private var bottomBar: some View {
        HStack(spacing: 0) {
            bottomButton(icon: "chevron.backward", label: "前のページへ戻る",
                         disabled: !model.canGoBack) {
                model.goBack()
            }
            bottomButton(icon: "chevron.forward", label: "次のページへ進む",
                         disabled: !model.canGoForward) {
                model.goForward()
            }
            bottomButton(icon: "house", label: "スタートページへ戻る") {
                model.goHome()
            }
            bottomButton(icon: "plus.square.on.square", label: "新しいタブを開く") {
                tabs.addTab()
            }

            Spacer()

            bottomButton(icon: showTools ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver",
                         label: showTools ? "ツールパネルを閉じる" : "ツールパネルを開く") {
                withAnimation(.easeOut(duration: 0.2)) {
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
                    tabs.addWindow()
                } label: {
                    Label("新しいウィンドウ", systemImage: "plus.rectangle.on.rectangle")
                }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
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
        .padding(.horizontal, 4)
    }

    private func bottomButton(icon: String, label: String, disabled: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(disabled)
        .accessibilityLabel(label)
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
            VStack(spacing: 20) {
                VStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Devブラウザ")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("URLバーにURLか検索語を入力するか、\n下のショートカットから開いてください")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 36)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(shortcuts, id: \.name) { shortcut in
                        Button {
                            model.loadURL(shortcut.url)
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: shortcut.icon)
                                    .font(.title2)
                                Text(shortcut.name)
                                    .font(.caption)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground))
    }
}
