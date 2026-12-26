import SwiftUI
import WebKit

// MARK: - Cookie

struct CookiesToolView: View {
    @ObservedObject var model: BrowserModel
    /// 前回の表示範囲を覚えておく
    @AppStorage("devbrowser_cookie_current_site_only") private var onlyCurrentSite = true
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
            HStack(spacing: DBSpace.s) {
                Toggle("現在のサイトのみ", isOn: $onlyCurrentSite)
                    .font(.caption)
                    .toggleStyle(.switch)
                    .tint(.dbAccent)
                    .fixedSize()
                    .frame(minHeight: 44)
                Spacer(minLength: 0)
                Text("\(filtered.count)件")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                DBIconButton(icon: "arrow.clockwise", label: "Cookieを更新") {
                    model.fetchCookies()
                }
            }
            .padding(.horizontal, DBSpace.m)
            .padding(.bottom, DBSpace.xs)

            if filtered.isEmpty {
                DBEmptyState(icon: "key",
                             message: onlyCurrentSite
                                ? "現在のサイトのCookieはありません。「現在のサイトのみ」をOFFにすると、このウィンドウ内の全サイト分が見えます。ログイン直後なら更新ボタンを押してください。"
                                : "Cookieはまだありません。サイトにログインしてから更新ボタンを押してください。")
            } else {
            List {
                ForEach(filtered, id: \.self) { cookie in
                    VStack(alignment: .leading, spacing: DBSpace.xs) {
                        HStack(spacing: DBSpace.s) {
                            Text(cookie.name)
                                .font(.system(.caption, design: .monospaced))
                                .fontWeight(.semibold)
                                .lineLimit(1)
                            if cookie.isHTTPOnly {
                                DBChip(text: "HttpOnly", monospaced: true)
                            }
                            if cookie.isSecure {
                                DBChip(text: "Secure", monospaced: true)
                            }
                            Spacer(minLength: 0)
                            Button {
                                UIPasteboard.general.string = cookie.value
                                copiedMessage = "\(cookie.name) の値をコピーしました"
                                DBHaptics.success()
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.dbPressable)
                            .accessibilityLabel("\(cookie.name)の値をコピー")
                        }
                        Text(cookie.value)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Text(cookie.domain + cookie.path)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, DBSpace.xs)
                    .contentShape(Rectangle())
                    // 行そのものをタップしても値をコピーできる
                    .onTapGesture {
                        UIPasteboard.general.string = cookie.value
                        copiedMessage = "\(cookie.name) の値をコピーしました"
                        DBHaptics.success()
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: DBSpace.m, bottom: 4, trailing: DBSpace.m))
                    .listRowSeparatorTint(Color.dbHairline.opacity(0.55))
                }
                .onDelete { offsets in
                    for index in offsets {
                        model.deleteCookie(filtered[index])
                    }
                }
            }
            .listStyle(.plain)
            }

            DBHairline()
            HStack(spacing: DBSpace.s) {
                Button {
                    UIPasteboard.general.string = model.cookieHeader(forHost: model.currentHost)
                    copiedMessage = "現在のサイトのCookieヘッダーをコピーしました"
                    DBHaptics.success()
                } label: {
                    Label("現在のサイト分をまとめてコピー", systemImage: "doc.on.doc")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .padding(.horizontal, DBSpace.m)
                        .frame(minHeight: 44)
                        .dbCard(radius: DBRadius.m)
                        .contentShape(RoundedRectangle(cornerRadius: DBRadius.m, style: .continuous))
                }
                .buttonStyle(.dbPressable)
                .disabled(model.currentHost.isEmpty)
                .opacity(model.currentHost.isEmpty ? 0.4 : 1)
                Spacer(minLength: 0)
                if let copiedMessage {
                    Label(copiedMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, DBSpace.m)
            .padding(.vertical, DBSpace.s)
        }
        .dbSpringAnimation(.dbSpringQuick, value: onlyCurrentSite)
        .dbSpringAnimation(.dbSpringQuick, value: copiedMessage)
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
        ScrollView {
            VStack(alignment: .leading, spacing: DBSpace.l) {
                DBMessage(text: "このウィンドウの保存データだけを削除します。他のウィンドウには影響しません。削除すると、このウィンドウでは各サイトからログアウトします。",
                          kind: .info)

                VStack(spacing: 0) {
                    dataButton(label: "キャッシュを削除", icon: "archivebox", kinds: ["cache"])
                    DBHairline(leadingInset: 52)
                    dataButton(label: "Cookieをすべて削除", icon: "key", kinds: ["cookies"])
                    DBHairline(leadingInset: 52)
                    dataButton(label: "ローカルストレージ等を削除", icon: "internaldrive", kinds: ["storage"])
                }
                .dbCard(radius: DBRadius.l)

                VStack(spacing: 0) {
                    dataButton(label: "すべてのデータを削除", icon: "trash",
                               kinds: ["cache", "cookies", "storage"], destructive: true)
                }
                .dbCard(radius: DBRadius.l)

                if let message = model.dataMessage {
                    DBMessage(text: message, kind: .success)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DBSpace.l)
        }
        .confirmationDialog(
            "\(pendingLabel)しますか？",
            isPresented: Binding(
                get: { pendingKinds != nil },
                set: { if !$0 { pendingKinds = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(pendingLabel, role: .destructive) {
                DBHaptics.warning()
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

    private func dataButton(label: String, icon: String, kinds: Set<String>,
                            destructive: Bool = false) -> some View {
        Button {
            pendingLabel = label
            pendingKinds = kinds
        } label: {
            HStack(spacing: DBSpace.m) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(destructive ? Color.red : Color.dbAccent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DBSpace.l)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dbPressable)
    }
}
