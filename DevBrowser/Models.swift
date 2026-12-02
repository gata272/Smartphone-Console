import Foundation

/// コンソールの1行
struct ConsoleEntry: Identifiable {
    var id = UUID()
    var level: String   // log / info / warn / error / debug / input / result
    var text: String
    var date = Date()
}

/// ネットワークの1件
struct NetworkEntry: Identifiable {
    var id: String
    var kind: String    // fetch / xhr / resource
    var method: String
    var url: String
    var status: Int?
    var durationMs: Int?
    var responsePreview: String?

    var urlPath: String {
        if let components = URLComponents(string: url) {
            let path = components.path.isEmpty ? "/" : components.path
            return (components.host ?? "") + path
        }
        return url
    }
}

/// 要素ピッカーで選んだ要素の情報
struct PickedElement {
    var tag: String
    var path: String
    var rect: String
    var attributes: [String: String]
    var styles: [String: String]
    var outerHTML: String
}

/// DOMツリーのノード
struct DOMNode: Identifiable {
    var id: String
    var tag: String
    var attrs: [String: String]
    var children: [DOMNode]

    static func build(_ dict: [String: Any], path: String) -> DOMNode {
        var attrs: [String: String] = [:]
        if let rawAttrs = dict["attrs"] as? [String: Any] {
            for (key, value) in rawAttrs {
                attrs[key] = String(describing: value)
            }
        }
        var children: [DOMNode] = []
        if let rawChildren = dict["children"] as? [[String: Any]] {
            children = rawChildren.enumerated().map { index, child in
                DOMNode.build(child, path: path + "/" + String(index))
            }
        }
        return DOMNode(
            id: path,
            tag: dict["tag"] as? String ?? "?",
            attrs: attrs,
            children: children
        )
    }

    /// ツリー行に出す短い補足（#id .class）
    var summary: String {
        var text = ""
        if let idValue = attrs["id"], !idValue.isEmpty {
            text += "#" + idValue
        }
        if let classValue = attrs["class"], !classValue.isEmpty {
            let classes = classValue.split(separator: " ").prefix(2)
            if !classes.isEmpty {
                text += " ." + classes.joined(separator: " .")
            }
        }
        return text
    }
}
