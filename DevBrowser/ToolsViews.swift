import SwiftUI
import UIKit

// MARK: - コンソール

struct ConsoleToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var input = ""
    @State private var filter = ""
    @State private var errorsOnly = false

    private var visibleEntries: [ConsoleEntry] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return model.consoleEntries.filter { entry in
            (!errorsOnly || entry.level == "error" || entry.level == "warn")
                && (q.isEmpty || entry.text.lowercased().contains(q))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(filter.isEmpty && !errorsOnly ? "\(model.consoleEntries.count)件" : "\(visibleEntries.count) / \(model.consoleEntries.count)件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                TextField("絞り込む", text: $filter)
                    .font(.caption)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(maxWidth: 140)
                Toggle("エラーだけ", isOn: $errorsOnly)
                    .font(.caption)
                    .toggleStyle(.button)
                    .frame(minHeight: 44)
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
                        if !model.consoleEntries.isEmpty && visibleEntries.isEmpty {
                            Text("絞り込みに合うログはありません。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        }
                        if model.consoleEntries.isEmpty {
                            Text(model.injectionEnabled
                                 ? "まだ出力がありません。下の欄でJavaScriptを実行するか、ページを再読み込みしてください。"
                                 : "まだ出力がありません。ページ側のログを受け取るには、下部バーの「…」メニューで注入をONにして再読み込みしてください。下の欄のJavaScript実行はそのまま使えます。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        }
                        ForEach(visibleEntries) { entry in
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
    @State private var showImages = false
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
                    showImages = false
                    model.fetchDomTree()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)

                Button("ソースを表示") {
                    showSource = true
                    showImages = false
                    model.fetchSource()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)

                Button("画像一覧") {
                    showSource = false
                    showImages = true
                    model.picked = nil
                    model.fetchPageImages()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            if model.pickerOn {
                Text("ページ内の要素をタップすると、属性・スタイルと、その中の画像がここに出ます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
            if let message = model.imageMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(message.contains("失敗") || message.contains("許可") ? .red : .green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }

            if let picked = model.picked {
                pickedDetail(picked)
            } else if showImages {
                pageImageList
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
                    Text("「要素を選択」でページ内の要素をタップすると、\n属性・スタイルと中の画像・音声・動画が表示されます。\n「画像一覧」ではページ内の全画像を保存できます")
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
                if !picked.media.isEmpty {
                    Text("この要素の音声・動画（\(picked.media.count)件）")
                        .font(.caption)
                        .fontWeight(.semibold)
                    ForEach(picked.media) { media in
                        MediaRowView(media: media, model: model)
                    }
                }
                if !picked.images.isEmpty {
                    HStack {
                        Text("この要素の画像（\(picked.images.count)件）")
                            .font(.caption)
                            .fontWeight(.semibold)
                        Spacer()
                        if picked.images.count > 1 {
                            Button("すべて保存") {
                                model.saveAllImages(picked.images)
                            }
                            .font(.caption)
                        }
                    }
                    ForEach(picked.images) { image in
                        ImageRowView(image: image, model: model)
                    }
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
        .sheet(item: Binding(
            get: { model.downloadedMediaURL.map { MediaShareItem(url: $0) } },
            set: { if $0 == nil { model.downloadedMediaURL = nil } }
        )) { item in
            ShareSheetView(url: item.url)
        }
    }
}

/// 音声・動画1件の行（種類・長さ・ダウンロード・URLコピー）
struct MediaRowView: View {
    var media: PageMedia
    @ObservedObject var model: BrowserModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: media.kind == "audio" ? "waveform" : "film")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(media.kindText) ・ \(media.durationText)\(media.isHLS ? " ・ HLS" : "")\(media.isBlob ? " ・ blob再生" : "")\(media.isData ? " ・ データ埋め込み" : "")")
                    .font(.caption)
                    .fontWeight(.semibold)
                Text(media.isData ? "data:埋め込み（\(media.url.count)文字）" : media.url)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = media.url
                model.imageMessage = "\(media.kindText)URLをコピーしました"
            } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(media.kindText)URLをコピー")
            Button {
                model.downloadMedia(media)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(media.kindText)をダウンロード")
        }
    }
}

private struct MediaShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

private struct ShareSheetView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 画像1件の行（サムネイル・サイズ・保存・URLコピー）
struct ImageRowView: View {
    var image: PageImage
    @ObservedObject var model: BrowserModel

    var body: some View {
        HStack(spacing: 8) {
            AsyncImage(url: URL(string: image.url)) { phase in
                switch phase {
                case .success(let loaded):
                    loaded.resizable().scaledToFill()
                default:
                    Color.gray.opacity(0.25)
                }
            }
            .frame(width: 44, height: 44)
            .clipped()
            .cornerRadius(4)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(image.kindText) ・ \(image.sizeText)")
                    .font(.caption)
                    .fontWeight(.semibold)
                Text(image.url)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = image.url
                model.imageMessage = "画像URLをコピーしました"
            } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("画像URLをコピー")
            Button {
                model.saveImage(image)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("写真に保存")
        }
    }
}

extension ElementsToolView {
    /// ページ内の全画像リスト
    var pageImageList: some View {
        Group {
            if let images = model.pageImages {
                if images.isEmpty {
                    VStack {
                        Spacer()
                        Text("このページに画像が見つかりませんでした")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("ページ内の画像（\(images.count)件、大きい順）")
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                Spacer()
                                Button("すべて保存") {
                                    model.saveAllImages(images)
                                }
                                .font(.caption)
                            }
                            ForEach(images) { image in
                                ImageRowView(image: image, model: model)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                }
            } else {
                VStack {
                    Spacer()
                    ProgressView("画像を集めています…")
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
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
    @State private var filter = ""
    @State private var failuresOnly = false

    private var visibleEntries: [NetworkEntry] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return model.networkEntries.filter { entry in
            let failed = (entry.status ?? 0) >= 400
            return (!failuresOnly || failed)
                && (q.isEmpty || entry.url.lowercased().contains(q)
                    || entry.method.lowercased().contains(q)
                    || String(entry.status ?? 0).contains(q))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(filter.isEmpty && !failuresOnly ? "\(model.networkEntries.count)件" : "\(visibleEntries.count) / \(model.networkEntries.count)件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                TextField("絞り込む", text: $filter)
                    .font(.caption)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(maxWidth: 130)
                Toggle("失敗だけ", isOn: $failuresOnly)
                    .font(.caption)
                    .toggleStyle(.button)
                    .frame(minHeight: 44)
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
                         : "まだ記録がありません。通信を記録するには、下部バーの「…」メニューで注入をONにしてページを再読み込みしてください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(10)
            } else {
            List(Array(visibleEntries.reversed())) { entry in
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
