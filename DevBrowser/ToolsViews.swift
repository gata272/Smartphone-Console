import SwiftUI
import UIKit

// MARK: - コンソール

struct ConsoleToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var input = ""
    @State private var filter = ""
    /// 前回の絞り込み状態を覚えておく
    @AppStorage("devbrowser_console_errors_only") private var errorsOnly = false
    @FocusState private var inputFocused: Bool

    private var visibleEntries: [ConsoleEntry] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return model.consoleEntries.filter { entry in
            (!errorsOnly || entry.level == "error" || entry.level == "warn")
                && (q.isEmpty || entry.text.lowercased().contains(q))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DBSpace.s) {
                Text(filter.isEmpty && !errorsOnly ? "\(model.consoleEntries.count)件" : "\(visibleEntries.count) / \(model.consoleEntries.count)件")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                DBFilterField(placeholder: "絞り込む", text: $filter)
                    .frame(maxWidth: 160)
                Toggle("エラーだけ", isOn: $errorsOnly)
                    .font(.caption)
                    .toggleStyle(.button)
                    .tint(.dbAccent)
                    .frame(minHeight: 44)
                    .fixedSize()
                Spacer(minLength: 0)
                DBIconButton(icon: "trash", label: "ログを消去",
                             disabled: model.consoleEntries.isEmpty) {
                    model.clearConsole()
                }
            }
            .padding(.horizontal, DBSpace.m)
            .padding(.bottom, DBSpace.xs)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if !model.consoleEntries.isEmpty && visibleEntries.isEmpty {
                            DBEmptyState(icon: "line.3.horizontal.decrease.circle",
                                         message: "絞り込みに合うログはありません。")
                        }
                        if model.consoleEntries.isEmpty {
                            DBEmptyState(icon: "terminal",
                                         message: model.injectionEnabled
                                            ? "まだ出力がありません。下の欄でJavaScriptを実行するか、ページを再読み込みしてください。"
                                            : "まだ出力がありません。ページ側のログを受け取るには、下部バーの「…」メニューで注入をONにして再読み込みしてください。下の欄のJavaScript実行はそのまま使えます。")
                        }
                        ForEach(visibleEntries) { entry in
                            HStack(alignment: .top, spacing: DBSpace.s) {
                                Rectangle()
                                    .fill(color(for: entry.level))
                                    .frame(width: 2)
                                Text(entry.text)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(color(for: entry.level))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button {
                                    UIPasteboard.general.string = entry.text
                                    DBHaptics.success()
                                } label: {
                                    Label("コピー", systemImage: "doc.on.doc")
                                }
                            }
                            .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DBSpace.m)
                    .padding(.vertical, DBSpace.xs)
                }
                .onChange(of: model.consoleEntries.count) { _ in
                    if let last = model.consoleEntries.last {
                        withAnimation(.dbSpringQuick) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            DBHairline()
            HStack(spacing: DBSpace.s) {
                HStack(spacing: DBSpace.s) {
                    Text(">")
                        .font(.system(.subheadline, design: .monospaced))
                        .fontWeight(.bold)
                        .foregroundStyle(Color.dbAccent)
                        .accessibilityHidden(true)
                    TextField("JavaScript（例: document.title）", text: $input)
                        .font(.system(.subheadline, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .focused($inputFocused)
                        .onSubmit { run() }
                }
                .padding(.horizontal, DBSpace.m)
                .frame(minHeight: 44)
                .dbCard(radius: DBRadius.m)
                Button {
                    run()
                } label: {
                    Label("実行", systemImage: "play.fill")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .padding(.horizontal, DBSpace.m)
                        .frame(minHeight: 44)
                        .foregroundStyle(.white)
                        .background(Color.dbAccent, in: RoundedRectangle(cornerRadius: DBRadius.m, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: DBRadius.m, style: .continuous))
                }
                .buttonStyle(.dbPressable)
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(input.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            }
            .padding(DBSpace.s)
        }
    }

    private func run() {
        model.evaluateConsole(input)
        input = ""
        // 連続で実行できるよう、キーボードを閉じない
        inputFocused = true
    }

    private func color(for level: String) -> Color {
        switch level {
        case "error": return .red
        case "warn": return .orange
        case "result": return .green
        case "input": return .dbAccent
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
            HStack(spacing: DBSpace.s) {
                Circle()
                    .fill(model.injectionEnabled ? (model.injectAlive == true ? Color.green : Color.orange) : Color.gray)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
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
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
                    .buttonStyle(.dbPressable)
                } else {
                    Button("注入をONにする") {
                        model.injectionEnabled = true
                    }
                    .font(.caption)
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
                    .buttonStyle(.dbPressable)
                }
            }
            .padding(.horizontal, DBSpace.m)
            .padding(.bottom, DBSpace.xs)
            if let message = model.elementsMessage {
                DBMessage(text: message, kind: .error)
                    .padding(.horizontal, DBSpace.m)
                    .padding(.bottom, DBSpace.s)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DBSpace.s) {
                    actionChip(label: model.pickerOn ? "選択を中止" : "要素を選択",
                               icon: model.pickerOn ? "hand.tap.fill" : "hand.tap",
                               isActive: model.pickerOn) {
                        model.setPicker(!model.pickerOn)
                    }
                    actionChip(label: "DOMツリー", icon: "list.bullet.indent", isActive: false) {
                        showSource = false
                        showImages = false
                        model.fetchDomTree()
                    }
                    actionChip(label: "ソース", icon: "chevron.left.forwardslash.chevron.right", isActive: showSource) {
                        showSource = true
                        showImages = false
                        model.fetchSource()
                    }
                    actionChip(label: "画像一覧", icon: "photo.on.rectangle", isActive: showImages) {
                        showSource = false
                        showImages = true
                        model.picked = nil
                        model.fetchPageImages()
                    }
                }
                .padding(.horizontal, DBSpace.m)
            }
            .padding(.bottom, DBSpace.s)
            if model.pickerOn {
                DBMessage(text: "ページ内の要素をタップすると、属性・スタイルと、その中の画像がここに出ます。", kind: .info)
                    .padding(.horizontal, DBSpace.m)
                    .padding(.bottom, DBSpace.s)
            }
            if let message = model.imageMessage {
                DBMessage(text: message,
                          kind: message.contains("失敗") || message.contains("許可") ? .error : .success)
                    .padding(.horizontal, DBSpace.m)
                    .padding(.bottom, DBSpace.s)
            }

            if let picked = model.picked {
                pickedDetail(picked)
            } else if showImages {
                pageImageList
            } else if showSource {
                ScrollView {
                    if let source = model.pageSource {
                        DBCodeBlock(text: source)
                            .padding(DBSpace.m)
                    } else {
                        ProgressView("読み込み中…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, DBSpace.xl)
                    }
                }
            } else if let root = model.domRoot {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        DOMNodeView(node: root, depth: 0) { node in
                            selectedNode = node
                        }
                        if let selectedNode {
                            VStack(alignment: .leading, spacing: DBSpace.xs) {
                                Text("<\(selectedNode.tag)> \(selectedNode.summary)")
                                    .font(.system(.caption, design: .monospaced))
                                    .fontWeight(.semibold)
                                ForEach(Array(selectedNode.attrs.keys.sorted()), id: \.self) { key in
                                    DBKeyValueRow(key: key, value: selectedNode.attrs[key] ?? "")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(DBSpace.m)
                            .dbCard()
                            .padding(.top, DBSpace.s)
                        }
                    }
                    .padding(DBSpace.s)
                }
            } else {
                DBEmptyState(icon: "hand.tap",
                             message: "「要素を選択」でページ内の要素をタップすると、属性・スタイルと中の画像・音声・動画が表示されます。「画像一覧」ではページ内の全画像を保存できます。")
            }
        }
        .dbSpringAnimation(.dbSpringQuick, value: showSource)
        .dbSpringAnimation(.dbSpringQuick, value: showImages)
        .dbSpringAnimation(.dbSpringQuick, value: model.pickerOn)
        .dbSpringAnimation(.dbSpringQuick, value: model.imageMessage)
    }

    /// 要素ツールの操作チップ。選択中はアクセントで塗る
    private func actionChip(label: String, icon: String, isActive: Bool,
                            action: @escaping () -> Void) -> some View {
        Button {
            DBHaptics.selection()
            withAnimation(.dbSpringQuick) { action() }
        } label: {
            Label(label, systemImage: icon)
                .font(.caption)
                .fontWeight(.semibold)
                .padding(.horizontal, DBSpace.m)
                .frame(minHeight: 44)
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .background(isActive ? Color.dbAccent : Color.dbSurface,
                            in: Capsule())
                .overlay {
                    if !isActive {
                        Capsule().strokeBorder(Color.dbHairline.opacity(0.55), lineWidth: 0.5)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.dbPressable)
    }

    private func pickedDetail(_ picked: PickedElement) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DBSpace.l) {
                VStack(alignment: .leading, spacing: DBSpace.xs) {
                    HStack(spacing: DBSpace.s) {
                        Text("<\(picked.tag)>")
                            .font(.system(.subheadline, design: .monospaced))
                            .fontWeight(.bold)
                            .foregroundStyle(Color.dbAccent)
                        DBChip(text: picked.rect, monospaced: true)
                        Spacer()
                        DBIconButton(icon: "xmark.circle", label: "要素の詳細を閉じる") {
                            model.picked = nil
                        }
                    }
                    Text(picked.path)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }

                if !picked.attributes.isEmpty {
                    VStack(alignment: .leading, spacing: DBSpace.xs) {
                        DBSectionHeader(title: "属性", count: picked.attributes.count)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(picked.attributes.keys.sorted()), id: \.self) { key in
                                DBKeyValueRow(key: key, value: picked.attributes[key] ?? "")
                            }
                        }
                        .padding(DBSpace.m)
                        .dbCard()
                    }
                }

                VStack(alignment: .leading, spacing: DBSpace.xs) {
                    DBSectionHeader(title: "スタイル（主要項目）")
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(picked.styles.keys.sorted()), id: \.self) { key in
                            DBKeyValueRow(key: key, value: picked.styles[key] ?? "")
                        }
                    }
                    .padding(DBSpace.m)
                    .dbCard()
                }

                if !picked.media.isEmpty {
                    VStack(alignment: .leading, spacing: DBSpace.xs) {
                        DBSectionHeader(title: "この要素の音声・動画", count: picked.media.count)
                        ForEach(picked.media) { media in
                            MediaRowView(media: media, model: model)
                        }
                    }
                }

                if !picked.images.isEmpty {
                    VStack(alignment: .leading, spacing: DBSpace.xs) {
                        HStack {
                            DBSectionHeader(title: "この要素の画像", count: picked.images.count)
                            if picked.images.count > 1 {
                                Button("すべて保存") {
                                    model.saveAllImages(picked.images)
                                }
                                .font(.caption)
                                .fontWeight(.semibold)
                                .frame(minHeight: 44)
                                .buttonStyle(.dbPressable)
                                .fixedSize()
                            }
                        }
                        ForEach(picked.images) { image in
                            ImageRowView(image: image, model: model)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: DBSpace.xs) {
                    DBSectionHeader(title: "outerHTML")
                    DBCodeBlock(text: picked.outerHTML)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DBSpace.m)
        }
        .sheet(item: Binding(
            get: { model.downloadedMediaURL.map { MediaShareItem(url: $0) } },
            set: { if $0 == nil { model.downloadedMediaURL = nil } }
        )) { item in
            ShareSheetView(url: item.url)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// 音声・動画1件の行（種類・長さ・ダウンロード・URLコピー）
struct MediaRowView: View {
    var media: PageMedia
    @ObservedObject var model: BrowserModel

    var body: some View {
        HStack(spacing: DBSpace.m) {
            Image(systemName: media.kind == "audio" ? "waveform" : "film")
                .font(.title3)
                .foregroundStyle(Color.dbAccent)
                .frame(width: 44, height: 44)
                .dbCard(radius: DBRadius.s)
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
                DBHaptics.success()
            } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dbPressable)
            .accessibilityLabel("\(media.kindText)URLをコピー")
            Button {
                DBHaptics.selection()
                model.downloadMedia(media)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dbPressable)
            .accessibilityLabel("\(media.kindText)をダウンロード")
        }
        .padding(.vertical, DBSpace.xs)
        .contentShape(Rectangle())
        // 行そのものをタップしてもダウンロードできる（小さいボタンを狙わない）
        .onTapGesture {
            DBHaptics.selection()
            model.downloadMedia(media)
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
        HStack(spacing: DBSpace.m) {
            AsyncImage(url: URL(string: image.url)) { phase in
                switch phase {
                case .success(let loaded):
                    loaded.resizable().scaledToFill()
                default:
                    ZStack {
                        Color.dbSurface
                        Image(systemName: "photo")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: DBRadius.s, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DBRadius.s, style: .continuous)
                    .strokeBorder(Color.dbHairline.opacity(0.55), lineWidth: 0.5)
            }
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
                DBHaptics.success()
            } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dbPressable)
            .accessibilityLabel("画像URLをコピー")
            Button {
                DBHaptics.selection()
                model.saveImage(image)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dbPressable)
            .accessibilityLabel("写真に保存")
        }
        .padding(.vertical, DBSpace.xs)
        .contentShape(Rectangle())
        // 行そのものをタップしても保存できる
        .onTapGesture {
            DBHaptics.selection()
            model.saveImage(image)
        }
    }
}

extension ElementsToolView {
    /// ページ内の全画像リスト
    var pageImageList: some View {
        Group {
            if let images = model.pageImages {
                if images.isEmpty {
                    DBEmptyState(icon: "photo.on.rectangle.angled",
                                 message: "このページに画像が見つかりませんでした。")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            HStack {
                                DBSectionHeader(title: "ページ内の画像（大きい順）", count: images.count)
                                Button("すべて保存") {
                                    model.saveAllImages(images)
                                }
                                .font(.caption)
                                .fontWeight(.semibold)
                                .frame(minHeight: 44)
                                .buttonStyle(.dbPressable)
                                .fixedSize()
                            }
                            ForEach(images) { image in
                                ImageRowView(image: image, model: model)
                                DBHairline(leadingInset: 60)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DBSpace.m)
                        .padding(.bottom, DBSpace.m)
                    }
                }
            } else {
                VStack(spacing: DBSpace.m) {
                    ProgressView()
                        .tint(.dbAccent)
                    Text("画像を集めています…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                            .foregroundStyle(Color.dbAccent)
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
            .padding(.leading, CGFloat(depth) * 14)
            .overlay(alignment: .leading) {
                if depth > 0 {
                    Rectangle()
                        .fill(Color.dbHairline.opacity(0.5))
                        .frame(width: 0.5)
                        .padding(.leading, CGFloat(depth - 1) * 14 + 16)
                }
            }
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
    /// 前回の絞り込み状態を覚えておく
    @AppStorage("devbrowser_network_failures_only") private var failuresOnly = false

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
            HStack(spacing: DBSpace.s) {
                Text(filter.isEmpty && !failuresOnly ? "\(model.networkEntries.count)件" : "\(visibleEntries.count) / \(model.networkEntries.count)件")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                DBFilterField(placeholder: "絞り込む", text: $filter)
                    .frame(maxWidth: 140)
                Toggle("失敗だけ", isOn: $failuresOnly)
                    .font(.caption)
                    .toggleStyle(.button)
                    .tint(.dbAccent)
                    .frame(minHeight: 44)
                    .fixedSize()
                Spacer(minLength: 0)
                DBIconButton(icon: "arrow.clockwise", label: "リソースを更新") {
                    model.refreshResources()
                }
                DBIconButton(icon: "trash", label: "記録を消去",
                             disabled: model.networkEntries.isEmpty) {
                    model.clearNetwork()
                    selected = nil
                }
            }
            .padding(.horizontal, DBSpace.m)
            .padding(.bottom, DBSpace.xs)

            if model.networkEntries.isEmpty {
                DBEmptyState(icon: "arrow.up.arrow.down",
                             message: model.injectionEnabled
                                ? "まだ記録がありません。ページを再読み込みすると、fetch / XHRとリソースがここに並びます。"
                                : "まだ記録がありません。通信を記録するには、下部バーの「…」メニューで注入をONにしてページを再読み込みしてください。")
            } else {
            List(Array(visibleEntries.reversed())) { entry in
                Button {
                    DBHaptics.selection()
                    withAnimation(.dbSpringQuick) { selected = entry }
                } label: {
                    HStack(spacing: DBSpace.s) {
                        Text(entry.method.uppercased())
                            .font(.system(.caption2, design: .monospaced))
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        Text(statusText(entry))
                            .font(.system(.caption2, design: .monospaced))
                            .fontWeight(.semibold)
                            .foregroundStyle(statusColor(entry))
                            .frame(width: 32, alignment: .leading)
                        Text(entry.urlPath)
                            .font(.system(.caption2, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: DBSpace.s)
                        if let duration = entry.durationMs {
                            Text("\(duration)ms")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = entry.url
                        DBHaptics.success()
                    } label: {
                        Label("URLをコピー", systemImage: "doc.on.doc")
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: DBSpace.m, bottom: 6, trailing: DBSpace.m))
                .listRowSeparatorTint(Color.dbHairline.opacity(0.55))
            }
            .listStyle(.plain)
            }

            if let selected {
                DBHairline()
                VStack(alignment: .leading, spacing: DBSpace.s) {
                    HStack(spacing: DBSpace.s) {
                        Text(selected.method.uppercased())
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.bold)
                        Text(statusText(selected))
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.semibold)
                            .foregroundStyle(statusColor(selected))
                        Spacer()
                        DBIconButton(icon: "xmark.circle", label: "通信の詳細を閉じる") {
                            self.selected = nil
                        }
                    }
                    Text(selected.url)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(3)
                    if let preview = selected.responsePreview, !preview.isEmpty {
                        DBSectionHeader(title: "レスポンス")
                        ScrollView {
                            DBCodeBlock(text: preview)
                        }
                        .frame(maxHeight: 90)
                    }
                }
                .padding(.horizontal, DBSpace.m)
                .padding(.bottom, DBSpace.m)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .dbSpringAnimation(.dbSpringQuick, value: selected?.id)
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


// MARK: - 連打（オートクリック）

struct AutoClickToolView: View {
    @ObservedObject var model: BrowserModel
    @AppStorage("devbrowser_autoclick_selector") private var selector = ""
    @AppStorage("devbrowser_autoclick_interval") private var intervalMs = 500
    @AppStorage("devbrowser_autoclick_max") private var maxCount = 0
    @AppStorage("devbrowser_autoclick_burst") private var burst = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DBSpace.m) {
                VStack(alignment: .leading, spacing: DBSpace.s) {
                    Text("対象セレクタ")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("例: button.submit / #like", text: $selector)
                        .font(.system(.subheadline, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(.horizontal, DBSpace.m)
                        .frame(minHeight: 44)
                        .dbCard(radius: DBRadius.m)
                    if let picked = model.picked {
                        Button {
                            selector = picked.path
                        } label: {
                            Label("要素タブで選んだ要素を使う（\(picked.tag)）",
                                  systemImage: "scope")
                                .font(.caption.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .foregroundStyle(Color.dbAccent)
                    }
                }

                Stepper(value: $intervalMs, in: 10...5000, step: 10) {
                    HStack {
                        Text("間隔")
                        Spacer()
                        Text("\(intervalMs) ms")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)

                Stepper(value: $burst, in: 1...100, step: 1) {
                    HStack {
                        Text("1回あたり")
                        Spacer()
                        Text("\(burst)クリック（秒約\(burst * 1000 / max(intervalMs, 1))回）")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)

                Stepper(value: $maxCount, in: 0...1000000, step: 10) {
                    HStack {
                        Text("回数")
                        Spacer()
                        Text(maxCount == 0 ? "無制限" : "\(maxCount)回")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)

                if model.autoClickRunning {
                    HStack(spacing: DBSpace.m) {
                        Text("\(model.autoClickCount)回")
                            .font(.title3.weight(.semibold).monospacedDigit())
                        Spacer()
                        Button(role: .destructive) {
                            model.stopAutoClick()
                        } label: {
                            Label("止める", systemImage: "stop.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, DBSpace.m)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Button {
                        model.startAutoClick(selector: selector,
                                             intervalMs: intervalMs,
                                             maxCount: maxCount,
                                             burst: burst)
                    } label: {
                        Label("連打を開始", systemImage: "hand.tap.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(.white)
                            .background(Color.dbAccent,
                                        in: RoundedRectangle(cornerRadius: DBRadius.m,
                                                             style: .continuous))
                    }
                    .buttonStyle(.dbPressable)
                }

                if let message = model.autoClickMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("ページを移動すると止まります。ツールパネルを閉じても連打は続きます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(DBSpace.m)
        }
    }
}
