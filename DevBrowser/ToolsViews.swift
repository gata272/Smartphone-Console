import SwiftUI

// MARK: - コンソール

struct ConsoleToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var input = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(model.consoleEntries.count)件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("ログを消去") {
                    model.clearConsole()
                }
                .font(.caption)
                .frame(minHeight: 44)
                .disabled(model.consoleEntries.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if model.consoleEntries.isEmpty {
                            Text(model.injectionEnabled
                                 ? "まだ出力がありません。下の欄でJavaScriptを実行するか、ページを再読み込みしてください。"
                                 : "まだ出力がありません。ページ側のログを受け取るには、下部バーで注入をONにして再読み込みしてください。下の欄のJavaScript実行はそのまま使えます。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        }
                        ForEach(model.consoleEntries) { entry in
                            Text(entry.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(color(for: entry.level))
                                .textSelection(.enabled)
                                .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                }
                .onChange(of: model.consoleEntries.count) { _ in
                    if let last = model.consoleEntries.last {
                        withAnimation {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()
            HStack(spacing: 8) {
                TextField("JavaScript（例: document.title）", text: $input)
                    .font(.system(.subheadline, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { run() }
                Button("JSを実行") { run() }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(8)
        }
    }

    private func run() {
        model.evaluateConsole(input)
        input = ""
    }

    private func color(for level: String) -> Color {
        switch level {
        case "error": return .red
        case "warn": return .orange
        case "result": return .green
        case "input": return .blue
        case "info": return .secondary
        default: return .primary
        }
    }
}

// MARK: - 要素（Elements）

struct ElementsToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var showSource = false
    @State private var selectedNode: DOMNode?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.injectionEnabled ? (model.injectAlive == true ? Color.green : Color.orange) : Color.gray)
                    .frame(width: 8, height: 8)
                Text(model.injectionEnabled
                     ? (model.injectAlive == true ? "注入：動作中" : "注入：未確認（読み込み直後や切替直後は押してください）")
                     : "注入：OFF（この機能には注入ONが必要です）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if model.injectionEnabled {
                    Button("状態を確認") {
                        model.checkInjection()
                    }
                    .font(.caption)
                    .frame(minHeight: 44)
                } else {
                    Button("注入をONにする") {
                        model.injectionEnabled = true
                    }
                    .font(.caption)
                    .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            if let message = model.elementsMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }

            HStack(spacing: 8) {
                Button {
                    model.setPicker(!model.pickerOn)
                } label: {
                    Label(model.pickerOn ? "選択を中止" : "要素を選択",
                          systemImage: model.pickerOn ? "hand.tap.fill" : "hand.tap")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .tint(model.pickerOn ? .red : .accentColor)
                .frame(minHeight: 44)

                Button("DOMツリーを表示") {
                    showSource = false
                    model.fetchDomTree()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)

                Button("ソースを表示") {
                    showSource = true
                    model.fetchSource()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            if model.pickerOn {
                Text("ページ内の要素をタップすると、属性とスタイルがここに出ます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }

            if let picked = model.picked {
                pickedDetail(picked)
            } else if showSource {
                ScrollView {
                    Text(model.pageSource ?? "読み込み中…")
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
            } else if let root = model.domRoot {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        DOMNodeView(node: root, depth: 0) { node in
                            selectedNode = node
                        }
                        if let selectedNode {
                            Divider().padding(.vertical, 4)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("<\(selectedNode.tag)> \(selectedNode.summary)")
                                    .font(.system(.caption, design: .monospaced))
                                    .fontWeight(.semibold)
                                ForEach(Array(selectedNode.attrs.keys.sorted()), id: \.self) { key in
                                    Text("\(key) = \"\(selectedNode.attrs[key] ?? "")\"")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                        }
                    }
                    .padding(6)
                }
            } else {
                VStack {
                    Spacer()
                    Text("「要素を選択」でページ内の要素をタップすると、\n属性やスタイルが表示されます。\n「DOMツリー」でページ構造も確認できます")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func pickedDetail(_ picked: PickedElement) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("<\(picked.tag)>")
                        .font(.system(.subheadline, design: .monospaced))
                        .fontWeight(.semibold)
                    Text(picked.rect)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.picked = nil
                    } label: {
                        Image(systemName: "xmark.circle")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("要素の詳細を閉じる")
                }
                Text(picked.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if !picked.attributes.isEmpty {
                    Text("属性")
                        .font(.caption)
                        .fontWeight(.semibold)
                    ForEach(Array(picked.attributes.keys.sorted()), id: \.self) { key in
                        Text("\(key) = \"\(picked.attributes[key] ?? "")\"")
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                Text("スタイル（主要項目）")
                    .font(.caption)
                    .fontWeight(.semibold)
                ForEach(Array(picked.styles.keys.sorted()), id: \.self) { key in
                    Text("\(key)：\(picked.styles[key] ?? "")")
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
                Text("outerHTML")
                    .font(.caption)
                    .fontWeight(.semibold)
                Text(picked.outerHTML)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }
}

/// DOMツリーの再帰行
struct DOMNodeView: View {
    var node: DOMNode
    var depth: Int
    var onSelect: (DOMNode) -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if node.children.isEmpty {
                    Spacer()
                        .frame(width: 32)
                } else {
                    Button {
                        expanded.toggle()
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    onSelect(node)
                } label: {
                    HStack(spacing: 4) {
                        Text("<\(node.tag)>")
                            .font(.system(.caption2, design: .monospaced))
                        if !node.summary.isEmpty {
                            Text(node.summary)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("<\(node.tag)> \(node.summary)")
            }
            .padding(.leading, CGFloat(depth) * 12)
            if expanded {
                ForEach(node.children) { child in
                    DOMNodeView(node: child, depth: depth + 1, onSelect: onSelect)
                }
            }
        }
    }
}

// MARK: - Network

struct NetworkToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var selected: NetworkEntry?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(model.networkEntries.count)件（fetch / XHRとリソース）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("リソースを更新") {
                    model.refreshResources()
                }
                .font(.caption)
                .frame(minHeight: 44)
                Button("記録を消去") {
                    model.clearNetwork()
                    selected = nil
                }
                .font(.caption)
                .frame(minHeight: 44)
                .disabled(model.networkEntries.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            if model.networkEntries.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.injectionEnabled
                         ? "まだ記録がありません。ページを再読み込みすると、fetch / XHRとリソースがここに並びます。"
                         : "まだ記録がありません。通信を記録するには、下部バーで注入をONにしてページを再読み込みしてください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(10)
            } else {
            List(Array(model.networkEntries.reversed())) { entry in
                Button {
                    selected = entry
                } label: {
                    HStack(spacing: 6) {
                        Text(entry.method.uppercased())
                            .font(.system(.caption2, design: .monospaced))
                            .fontWeight(.semibold)
                            .frame(width: 52, alignment: .leading)
                        Text(statusText(entry))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(statusColor(entry))
                            .frame(width: 30, alignment: .leading)
                        Text(entry.urlPath)
                            .font(.system(.caption2, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        if let duration = entry.durationMs {
                            Text("\(duration)ms")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)
            }
            .listStyle(.plain)
            }

            if let selected {
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(selected.method.uppercased()) \(statusText(selected))")
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.semibold)
                        Spacer()
                        Button {
                            self.selected = nil
                        } label: {
                            Image(systemName: "xmark.circle")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("通信の詳細を閉じる")
                    }
                    Text(selected.url)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(3)
                    if let preview = selected.responsePreview, !preview.isEmpty {
                        Text("レスポンス")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView {
                            Text(preview)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 70)
                    }
                }
                .padding(8)
            }
        }
    }

    private func statusText(_ entry: NetworkEntry) -> String {
        if let status = entry.status {
            return status == 0 ? "ERR" : String(status)
        }
        return "…"
    }

    private func statusColor(_ entry: NetworkEntry) -> Color {
        guard let status = entry.status else { return .secondary }
        if status == 0 || status >= 400 { return .red }
        if status >= 300 { return .orange }
        return .green
    }
}
