import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var model = BrowserModel()
    @State private var showTools = true
    @State private var toolTab = 0
    @FocusState private var urlFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let toolTabs = ["コンソール", "要素", "Network", "Cookie", "データ"]

    private var userAgentLabel: String {
        switch model.userAgentKind {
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
                    TextField("URLまたは検索語（例: example.com）", text: $model.urlText)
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

            WebViewContainer(model: model)
                .id(model.injectionEnabled ? "with-tools" : "plain")

            if showTools {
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 380 : 300)
            }

            Divider()
            // 下部バー（戻る/進む・UA・注入・ツールは畳まない）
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

                Spacer()

                Menu {
                    Picker("ユーザーエージェント", selection: $model.userAgentKind) {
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
                    model.injectionEnabled.toggle()
                } label: {
                    Label(model.injectionEnabled ? "注入ON" : "注入OFF",
                          systemImage: model.injectionEnabled ? "syringe.fill" : "syringe")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.leading, 8)
                .accessibilityLabel(model.injectionEnabled ? "注入をOFFにする" : "注入をONにする")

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
            .onChange(of: model.userAgentKind) { _ in
                model.applyUserAgent()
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
}
