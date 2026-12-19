import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var tabs = TabsModel()
    @State private var showTools = true
    @State private var toolTab = 0
    @AppStorage("devbrowser_tool_height") private var toolHeight: Double = 300
    @State private var dragStartHeight: Double? = nil
    @FocusState private var urlFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            // URLバー（アドレスと再読み込みは常に見える場所に置く）
            HStack(spacing: 4) {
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
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("アドレスを消去")
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, urlFocused && !model.urlText.isEmpty ? 0 : 10)
                .frame(minHeight: 44)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                if model.isLoading {
                    Button {
                        model.stop()
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("読み込みを中止")
                } else {
                    Button {
                        model.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("ページを再読み込み")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            // タブバー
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

            ZStack {
                WebViewContainer(model: model)
                    .id(model.id)
                if model.showingStartPage {
                    StartPageView(model: model)
                }
            }

            if showTools {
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

            Divider()
            // 下部バー（戻る/進む・ホーム・UA・注入・ツールは畳まない）
            HStack(spacing: 0) {
                Button {
                    model.goBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!model.canGoBack)
                .accessibilityLabel("前のページへ戻る")

                Button {
                    model.goForward()
                } label: {
                    Image(systemName: "chevron.forward")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!model.canGoForward)
                .accessibilityLabel("次のページへ進む")

                Button {
                    model.goHome()
                } label: {
                    Image(systemName: "house")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("スタートページへ戻る")

                Spacer()

                Menu {
                    Picker("ユーザーエージェント", selection: Binding(
                        get: { tabs.settings.userAgentKind },
                        set: { tabs.settings.userAgentKind = $0 }
                    )) {
                        Text("iPhone（標準）").tag("iphone")
                        Text("Mac（PC表示）").tag("mac")
                        Text("iPad").tag("ipad")
                    }
                } label: {
                    Label(userAgentLabel, systemImage: "person.crop.rectangle")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("ユーザーエージェントを変更（現在: \(userAgentLabel)）")

                Button {
                    tabs.settings.injectionEnabled.toggle()
                } label: {
                    Label(tabs.settings.injectionEnabled ? "注入ON" : "注入OFF",
                          systemImage: tabs.settings.injectionEnabled ? "syringe.fill" : "syringe")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.leading, 8)
                .accessibilityLabel(tabs.settings.injectionEnabled ? "注入をOFFにする" : "注入をONにする")

                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showTools.toggle()
                    }
                } label: {
                    Label("ツール", systemImage: showTools ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.leading, 8)
                .accessibilityLabel(showTools ? "ツールパネルを閉じる" : "ツールパネルを開く")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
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

    /// タブの一覧と新規タブボタン
    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tabs.tabs) { tab in
                    HStack(spacing: 2) {
                        Text(tab.tabTitle)
                            .font(.caption)
                            .lineLimit(1)
                            .frame(maxWidth: 120, alignment: .leading)
                        Button {
                            tabs.closeTab(tab)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .frame(width: 28, height: 34)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("タブを閉じる")
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 2)
                    .frame(height: 34)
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
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("新しいタブを開く")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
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
