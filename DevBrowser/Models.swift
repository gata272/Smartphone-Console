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

/// ページ内（または選択要素内）の画像1件
struct PageImage: Identifiable {
    var url: String
    var kind: String    // img / srcset / lazy / picture / poster / background / link
    var width: Int
    var height: Int
    var id: String { url }

    var sizeText: String {
        width > 0 && height > 0 ? "\(width)×\(height)" : "サイズ不明"
    }

    var kindText: String {
        switch kind {
        case "srcset": return "高解像度版"
        case "lazy": return "遅延読み込み"
        case "picture": return "picture"
        case "poster": return "動画ポスター"
        case "background": return "背景画像"
        case "link": return "リンク先"
        default: return "画像"
        }
    }

    static func parse(_ list: [[String: Any]]) -> [PageImage] {
        list.compactMap { item in
            guard let url = item["url"] as? String, !url.isEmpty else { return nil }
            return PageImage(
                url: url,
                kind: item["kind"] as? String ?? "img",
                width: item["width"] as? Int ?? 0,
                height: item["height"] as? Int ?? 0
            )
        }
    }
}

/// 選択要素内（または近くのプレイヤー）の音声・動画1件
struct PageMedia: Identifiable {
    var url: String
    var kind: String    // audio / video
    var mime: String
    var duration: Double
    var id: String { url }

    var isBlob: Bool { url.hasPrefix("blob:") }
    var isData: Bool { url.hasPrefix("data:") }
    var isHLS: Bool { url.lowercased().contains(".m3u8") }
    var kindText: String { kind == "audio" ? "音声" : "動画" }
    var durationText: String {
        guard duration > 0, duration.isFinite else { return "長さ不明" }
        let s = Int(duration.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
    var fileName: String {
        if isData {
            // data:audio/mp4;base64,... のMIMEから拡張子を決める
            let header = url.prefix(40).lowercased()
            if header.contains("audio/mp4") || header.contains("audio/x-m4a") { return "media.m4a" }
            if header.contains("audio/mpeg") { return "media.mp3" }
            if header.contains("audio/wav") { return "media.wav" }
            if header.contains("audio/ogg") { return "media.ogg" }
            if header.contains("video/mp4") { return "media.mp4" }
            if header.contains("video/webm") { return "media.webm" }
            return kind == "audio" ? "media.m4a" : "media.mp4"
        }
        let name = URL(string: url)?.lastPathComponent ?? ""
        if !name.isEmpty, name.contains(".") { return name }
        let ext: String
        if mime.contains("mpeg") || mime.contains("mp3") { ext = "mp3" }
        else if mime.contains("mp4") { ext = kind == "audio" ? "m4a" : "mp4" }
        else if mime.contains("webm") { ext = "webm" }
        else if mime.contains("ogg") { ext = "ogg" }
        else if mime.contains("wav") { ext = "wav" }
        else { ext = kind == "audio" ? "m4a" : "mp4" }
        return "media.\(ext)"
    }

    static func parse(_ list: [[String: Any]]) -> [PageMedia] {
        list.compactMap { item in
            guard let url = item["url"] as? String, !url.isEmpty else { return nil }
            return PageMedia(url: url,
                             kind: item["kind"] as? String ?? "video",
                             mime: item["mime"] as? String ?? "",
                             duration: (item["duration"] as? NSNumber)?.doubleValue ?? 0)
        }
    }
}

/// 要素ピッカーで選んだ要素の情報
struct PickedElement {
    var tag: String
    var path: String
    var rect: String
    var attributes: [String: String]
    var styles: [String: String]
    var images: [PageImage]
    var media: [PageMedia] = []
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
