import SwiftUI
import WebKit

// MARK: - Cookie

struct CookiesToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var onlyCurrentSite = true
    @State private var copiedMessage: String?

    private var filtered: [HTTPCookie] {
        if onlyCurrentSite && !model.currentHost.isEmpty {
            let host = model.currentHost
            return model.cookies.filter { cookie in
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return host == domain || host.hasSuffix("." + domain) || domain.hasSuffix("." + host)
            }
        }
        return model.cookies
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("現在のサイトのみ", isOn: $onlyCurrentSite)
                    .font(.caption)
                    .toggleStyle(.switch)
                    .fixedSize()
                    .frame(minHeight: 44)
                Spacer()
                Text("\(filtered.count)件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Cookieを更新") {
                    model.fetchCookies()
                }
                .font(.caption)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            if filtered.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(onlyCurrentSite
                         ? "現在のサイトのCookieはありません。「現在のサイトのみ」をOFFにすると、このウィンドウ内の全サイト分が見えます。ログイン直後なら「Cookieを更新」を押してください。"
                         : "Cookieはまだありません。サイトにログインしてから「Cookieを更新」を押してください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(10)
            } else {
            List {
                ForEach(filtered, id: \.self) { cookie in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(cookie.name)
                                .font(.system(.caption, design: .monospaced))
                                .fontWeight(.semibold)
                            if cookie.isHTTPOnly {
                                Text("HttpOnly")
                                    .font(.caption2)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            if cookie.isSecure {
                                Text("Secure")
                                    .font(.caption2)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            Button {
                                UIPasteboard.general.string = cookie.value
                                copiedMessage = "\(cookie.name) の値をコピーしました"
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(cookie.name)の値をコピー")
                        }
                        Text(cookie.value)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Text(cookie.domain + cookie.path)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { offsets in
                    for index in offsets {
                        model.deleteCookie(filtered[index])
                    }
                }
            }
            .listStyle(.plain)
            }

            HStack {
                Button {
                    UIPasteboard.general.string = model.cookieHeader(forHost: model.currentHost)
                    copiedMessage = "現在のサイトのCookieヘッダーをコピーしました"
                } label: {
                    Label("現在のサイト分をまとめてコピー", systemImage: "doc.on.doc")
                        .font(.caption)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(model.currentHost.isEmpty)
                Spacer()
                if let copiedMessage {
                    Label(copiedMessage, systemImage: "checkmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .onAppear {
            model.fetchCookies()
        }
    }
}

// MARK: - データ削除

struct DataToolView: View {
    @ObservedObject var model: BrowserModel
    @State private var pendingKinds: Set<String>?
    @State private var pendingLabel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("このウィンドウの保存データだけを削除します。他のウィンドウには影響しません。削除すると、このウィンドウでは各サイトからログアウトします。")
                .font(.caption)
                .foregroundStyle(.secondary)

            dataButton(label: "キャッシュを削除", kinds: ["cache"])
            dataButton(label: "Cookieをすべて削除", kinds: ["cookies"])
            dataButton(label: "ローカルストレージ等を削除", kinds: ["storage"])
            dataButton(label: "すべてのデータを削除", kinds: ["cache", "cookies", "storage"], destructive: true)

            if let message = model.dataMessage {
                Label(message, systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .confirmationDialog(
            "\(pendingLabel)しますか？",
            isPresented: Binding(
                get: { pendingKinds != nil },
                set: { if !$0 { pendingKinds = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(pendingLabel, role: .destructive) {
                if let kinds = pendingKinds {
                    model.dataMessage = nil
                    model.clearData(kinds: kinds)
                }
                pendingKinds = nil
            }
            Button("キャンセル", role: .cancel) {
                pendingKinds = nil
            }
        } message: {
            Text("この操作は取り消せません。")
        }
    }

    private func dataButton(label: String, kinds: Set<String>, destructive: Bool = false) -> some View {
        Button {
            pendingLabel = label
            pendingKinds = kinds
        } label: {
            Text(label)
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .tint(destructive ? .red : .accentColor)
    }
}
