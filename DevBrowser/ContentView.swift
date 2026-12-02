import SwiftUI

struct ContentView: View {
    @StateObject private var model = BrowserModel()
    @State private var showTools = true
    @State private var toolTab = 0
    @FocusState private var urlFocused: Bool

    private let toolTabs = ["コンソール", "要素", "Network", "Cookie", "データ"]

    var body: some View {
        VStack(spacing: 0) {
            // URLバー
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: model.urlText.hasPrefix("https") ? "lock.fill" : "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("URLまたは検索語", text: $model.urlText)
                        .font(.subheadline)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .focused($urlFocused)
                        .onSubmit {
                            model.loadAddress()
                            urlFocused = false
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 9))

                if model.isLoading {
                    Button {
                        model.stop()
                    } label: {
                        Image(systemName: "xmark")
                    }
                } else {
                    Button {
                        model.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if model.isLoading {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
            }

            WebViewContainer(model: model)
                .id(model.injectionEnabled ? "with-tools" : "plain")

            if showTools {
                Divider()
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Picker("ツール", selection: $toolTab) {
                            ForEach(toolTabs.indices, id: \.self) { index in
                                Text(toolTabs[index]).tag(index)
                            }
                        }
                        .pickerStyle(.segmented)
                        Button {
                            withAnimation {
                                showTools = false
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("パネルを閉じる")
                    }
                    .padding(8)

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
                .frame(height: 300)
            }

            Divider()
            // 下部バー
            HStack {
                Button {
                    model.goBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.title3)
                }
                .disabled(!model.canGoBack)

                Button {
                    model.goForward()
                } label: {
                    Image(systemName: "chevron.forward")
                        .font(.title3)
                }
                .disabled(!model.canGoForward)
                .padding(.leading, 16)

                Spacer()

                Menu {
                    Picker("ユーザーエージェント", selection: $model.userAgentKind) {
                        Text("iPhone（標準）").tag("iphone")
                        Text("Mac（PC表示）").tag("mac")
                        Text("iPad").tag("ipad")
                    }
                } label: {
                    Label("UA", systemImage: "person.crop.rectangle")
                        .font(.subheadline)
                }

                Button {
                    model.injectionEnabled.toggle()
                } label: {
                    Label("注入", systemImage: model.injectionEnabled ? "syringe.fill" : "syringe")
                        .font(.subheadline)
                }
                .padding(.leading, 16)

                Button {
                    withAnimation {
                        showTools.toggle()
                    }
                } label: {
                    Label("ツール", systemImage: showTools ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver")
                        .font(.subheadline)
                }
                .padding(.leading, 16)
            }
            .onChange(of: model.userAgentKind) { _ in
                model.applyUserAgent()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}
