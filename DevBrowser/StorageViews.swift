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
                Spacer()
                Text("\(filtered.count)件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("更新") {
                    model.fetchCookies()
                }
                .font(.caption)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            List {
                ForEach(filtered, id: \.self) { cookie in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(cookie.name)
                                .font(.system(.caption, design: .monospaced))
                                .fontWeight(.bold)
                            if cookie.isHTTPOnly {
                                Text("HttpOnly")
                                    .font(.system(size: 9))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.25))
                                    .clipShape(Capsule())
                            }
                            if cookie.isSecure {
                                Text("Secure")
                                    .font(.system(size: 9))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.blue.opacity(0.2))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            Button {
                                UIPasteboard.general.string = cookie.value
                                copiedMessage = "\(cookie.name) の値をコピーしました"
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                        }
                        Text(cookie.value)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Text(cookie.domain + cookie.path)
                            .font(.system(size: 10))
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

            HStack {
                Button {
                    UIPasteboard.general.string = model.cookieHeader(forHost: model.currentHost)
                    copiedMessage = "現在のサイトのCookieヘッダーをコピーしました"
                } label: {
                    Label("現在のサイト分をまとめてコピー", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .disabled(model.currentHost.isEmpty)
                Spacer()
                if let copiedMessage {
                    Text(copiedMessage)
                        .font(.caption2)
                        .foregroundStyle(.green)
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
            Text("このブラウザ（全サイト共通）の保存データを削除します。削除すると各サイトからログアウトします。")
                .font(.caption)
                .foregroundStyle(.secondary)

            dataButton(label: "キャッシュを削除", kinds: ["cache"])
            dataButton(label: "Cookieをすべて削除", kinds: ["cookies"])
            dataButton(label: "ローカルストレージ等を削除", kinds: ["storage"])
            dataButton(label: "すべて削除", kinds: ["cache", "cookies", "storage"], destructive: true)

            if let message = model.dataMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .confirmationDialog(
            "\(pendingLabel)を削除しますか？",
            isPresented: Binding(
                get: { pendingKinds != nil },
                set: { if !$0 { pendingKinds = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("削除する", role: .destructive) {
                if let kinds = pendingKinds {
                    model.dataMessage = nil
                    model.clearData(kinds: kinds)
                }
                pendingKinds = nil
            }
            Button("キャンセル", role: .cancel) {
                pendingKinds = nil
            }
        }
    }

    private func dataButton(label: String, kinds: Set<String>, destructive: Bool = false) -> some View {
        Button {
            pendingLabel = label
            pendingKinds = kinds
        } label: {
            Text(label)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .tint(destructive ? .red : .accentColor)
    }
}
