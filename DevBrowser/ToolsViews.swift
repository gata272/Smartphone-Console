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
                Spacer()
                Button("消去") {
                    model.clearConsole()
                }
                .font(.caption)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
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
                TextField("JavaScriptを実行（例：document.title）", text: $input)
                    .font(.system(.subheadline, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { run() }
                Button("実行") { run() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("状態を確認") {
                    model.checkInjection()
                }
                .font(.caption2)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            if let message = model.elementsMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }

            HStack(spacing: 8) {
                Button {
                    model.setPicker(!model.pickerOn)
                } label: {
                    Label(model.pickerOn ? "選択中…（ページをタップ）" : "要素を選択",
                          systemImage: model.pickerOn ? "hand.tap.fill" : "hand.tap")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .tint(model.pickerOn ? .red : .accentColor)

                Button("DOMツリー") {
                    showSource = false
                    model.fetchDomTree()
                }
                .font(.caption)
                .buttonStyle(.bordered)

                Button("ソース") {
                    showSource = true
                    model.fetchSource()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            if let picked = model.picked {
                pickedDetail(picked)
            } else if showSource {
                ScrollView {
                    Text(model.pageSource ?? "読み込み中…")
                        .font(.system(size: 10, design: .monospaced))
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
                                    .fontWeight(.bold)
                                ForEach(Array(selectedNode.attrs.keys.sorted()), id: \.self) { key in
                                    Text("\(key) = \"\(selectedNode.attrs[key] ?? "")\"")
                                        .font(.system(size: 10, design: .monospaced))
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
                        .fontWeight(.bold)
                    Text(picked.rect)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.picked = nil
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                }
                Text(picked.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if !picked.attributes.isEmpty {
                    Text("属性")
                        .font(.caption)
                        .fontWeight(.bold)
                    ForEach(Array(picked.attributes.keys.sorted()), id: \.self) { key in
                        Text("\(key) = \"\(picked.attributes[key] ?? "")\"")
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                Text("スタイル（主要項目）")
                    .font(.caption)
                    .fontWeight(.bold)
                ForEach(Array(picked.styles.keys.sorted()), id: \.self) { key in
                    Text("\(key)：\(picked.styles[key] ?? "")")
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                }
                Text("outerHTML")
                    .font(.caption)
                    .fontWeight(.bold)
                Text(picked.outerHTML)
                    .font(.system(size: 10, design: .monospaced))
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
                        .frame(width: 16)
                } else {
                    Button {
                        expanded.toggle()
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9))
                            .frame(width: 16, height: 18)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    onSelect(node)
                } label: {
                    HStack(spacing: 4) {
                        Text("<\(node.tag)>")
                            .font(.system(size: 11, design: .monospaced))
                        if !node.summary.isEmpty {
                            Text(node.summary)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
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
                Text("\(model.networkEntries.count)件（fetch / XHR ＋ リソース）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("リソース更新") {
                    model.refreshResources()
                }
                .font(.caption)
                Button("消去") {
                    model.clearNetwork()
                    selected = nil
                }
                .font(.caption)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            List(Array(model.networkEntries.reversed())) { entry in
                Button {
                    selected = entry
                } label: {
                    HStack(spacing: 6) {
                        Text(entry.method.uppercased())
                            .font(.system(size: 10, design: .monospaced))
                            .fontWeight(.bold)
                            .frame(width: 52, alignment: .leading)
                        Text(statusText(entry))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(statusColor(entry))
                            .frame(width: 30, alignment: .leading)
                        Text(entry.urlPath)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        if let duration = entry.durationMs {
                            Text("\(duration)ms")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)

            if let selected {
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(selected.method.uppercased()) \(statusText(selected))")
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.bold)
                        Spacer()
                        Button {
                            self.selected = nil
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.caption)
                        }
                    }
                    Text(selected.url)
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(3)
                    if let preview = selected.responsePreview, !preview.isEmpty {
                        Text("レスポンス")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ScrollView {
                            Text(preview)
                                .font(.system(size: 10, design: .monospaced))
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
