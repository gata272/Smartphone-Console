import SwiftUI
import UIKit

// MARK: - デザイントークン
//
// Devブラウザの見た目の約束事をここに集約する。
// - 強い色は深いティール1色だけ。状態色（エラー等）は意味がある場所にだけ使う
// - 本文・一覧は静かな面（システム背景＋細い境界線）。素材（Material）は
//   浮遊する操作部品（バーを隠したときの復帰ボタン等）にだけ使う
// - 余白は4pt刻み、グループ間は内側の2倍。箱の入れ子は2段まで
// - 署名は「コンソールのプロンプト」：等幅の `>` とアクセント色の細い線

enum DBSpace {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

enum DBRadius {
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
}

extension Animation {
    /// 既定の動き。跳ねすぎず、止まるべきところで止まる
    static let dbSpring = Animation.spring(response: 0.35, dampingFraction: 1.0)
    /// タブ・チップ等の小さな切替用
    static let dbSpringQuick = Animation.spring(response: 0.28, dampingFraction: 1.0)
    /// パネル・バーの開閉用（少しゆっくり、行き過ぎない）
    static let dbSpringPanel = Animation.spring(response: 0.42, dampingFraction: 1.0)
}

/// Reduce Motionを尊重するspringアニメーション。
/// 「視差効果を減らす」がONのときはアニメーションなしで即時切り替える
private struct DBSpringAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var value: Value
    var animation: Animation

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    func dbSpringAnimation<Value: Equatable>(_ animation: Animation = .dbSpring,
                                             value: Value) -> some View {
        modifier(DBSpringAnimationModifier(value: value, animation: animation))
    }
}

/// 意味のある瞬間だけに使う触覚フィードバック。
/// 切替はselection、完了はsuccess、破壊的操作の確定はwarningに限る
enum DBHaptics {
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

extension Color {
    /// アプリ唯一の強い色（深いティール）。ダークでは少し明るくする
    static let dbAccent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.25, green: 0.78, blue: 0.82, alpha: 1)
            : UIColor(red: 0.0, green: 0.47, blue: 0.54, alpha: 1)
    })
    /// 入力欄・チップ・カードの静かな面
    static let dbSurface = Color(.secondarySystemBackground)
    /// カードの上に置く一段明るい面（入れ子はここまで）
    static let dbSurfaceRaised = Color(.tertiarySystemBackground)
    /// 区切りの細い線
    static let dbHairline = Color(.separator)
}

// MARK: - 押下フィードバック

/// 押すと少し縮むボタン。タップ領域は呼び出し側で44pt以上を確保する
struct DBPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? nil : .dbSpringQuick, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == DBPressableButtonStyle {
    static var dbPressable: DBPressableButtonStyle { DBPressableButtonStyle() }
}

// MARK: - 面と境界線

extension View {
    /// 静かなカード面：塗り＋細い境界線。影は使わない（浮遊部品だけ）
    func dbCard(radius: CGFloat = DBRadius.m, fill: Color = .dbSurface) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.dbHairline.opacity(0.55), lineWidth: 0.5)
            }
    }
}

/// 一覧の区切り。左端を本文に合わせて引く
struct DBHairline: View {
    var leadingInset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(Color.dbHairline.opacity(0.55))
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
    }
}

// MARK: - 見出し・空状態・メッセージ

/// セクション見出し。件数があれば等幅数字で添える
struct DBSectionHeader: View {
    var title: String
    var count: Int? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DBSpace.s) {
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            if let count {
                Text("\(count)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 空状態。説明は「次に何をすれば出るか」だけに絞る
struct DBEmptyState: View {
    var icon: String
    var message: String

    var body: some View {
        VStack(spacing: DBSpace.m) {
            Image(systemName: icon)
                .font(.title2)
                .fontWeight(.light)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(DBSpace.l)
    }
}

enum DBMessageKind {
    case error
    case success
    case info

    var icon: String {
        switch self {
        case .error: return "exclamationmark.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .error: return .red
        case .success: return .green
        case .info: return .dbAccent
        }
    }
}

/// その場に出す短い知らせ（エラー回復・完了）。色はアイコンと文字だけに使う
struct DBMessage: View {
    var text: String
    var kind: DBMessageKind = .info

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DBSpace.s) {
            Image(systemName: kind.icon)
                .font(.caption)
                .foregroundStyle(kind.color)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(kind == .error ? Color.red : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - チップ・絞り込み欄

/// 意味のある短い属性表示（HttpOnly、メソッド等）。装飾バッジには使わない
struct DBChip: View {
    var text: String
    var monospaced = false
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(monospaced ? .system(.caption2, design: .monospaced) : .caption2)
            .fontWeight(.medium)
            .lineLimit(1)
            .foregroundStyle(color)
            .padding(.horizontal, DBSpace.s)
            .padding(.vertical, 3)
            .dbCard(radius: DBRadius.s)
            .fixedSize()
    }
}

/// ツール共通の絞り込み欄。虫眼鏡＋消去ボタンで、打ち直しの手数を減らす
struct DBFilterField: View {
    var placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: DBSpace.xs) {
            Image(systemName: "magnifyingglass")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .font(.caption)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(width: 28, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.dbPressable)
                .accessibilityLabel("絞り込みを消去")
            }
        }
        .padding(.leading, DBSpace.s)
        .padding(.trailing, text.isEmpty ? DBSpace.s : 0)
        .frame(minHeight: 36)
        .dbCard(radius: DBRadius.s)
    }
}

// MARK: - コード表示

/// outerHTML・ソース・レスポンス等の等幅ブロック
struct DBCodeBlock: View {
    var text: String
    var fontSize: Font = .system(.caption2, design: .monospaced)

    var body: some View {
        Text(text)
            .font(fontSize)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DBSpace.m)
            .dbCard(radius: DBRadius.m)
    }
}

/// 属性・スタイルの「キー = 値」行。キーを等幅で揃えて目で追いやすくする
struct DBKeyValueRow: View {
    var key: String
    var value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DBSpace.s) {
            Text(key)
                .font(.system(.caption2, design: .monospaced))
                .fontWeight(.medium)
                .foregroundStyle(Color.dbAccent)
                .fixedSize(horizontal: true, vertical: false)
            Text(value)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - アイコンボタン

/// 44ptのタップ領域を持つアイコンボタン。選択中は塗り＋アクセント色
struct DBIconButton: View {
    var icon: String
    var label: String
    var isActive = false
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(isActive ? Color.dbAccent : Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dbPressable)
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityLabel(label)
    }
}
