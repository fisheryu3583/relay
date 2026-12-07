import Foundation
import Library

enum M4ErrorText {
    static func invalidURL() -> String {
        String(localized: "链接无效：请粘贴以 http:// 或 https:// 开头的订阅链接。")
    }

    static func clipboardEmpty() -> String {
        String(localized: "剪贴板里没有链接。请先复制订阅链接。")
    }

    static func importMessage(_ error: Error) -> String {
        if let parseError = error as? SubscriptionParseError {
            switch parseError {
            case .noSupportedNodes:
                return String(localized: "订阅里没有可用节点：请更换订阅链接。")
            case .allNodesRequirePlugin:
                return String(localized: "订阅里的节点都需要 obfs 等插件，当前版本不支持：请换一个订阅或节点。")
            case .allNodesAreInfo:
                return String(localized: "订阅里只有说明节点，没有可用节点：请更换订阅链接。")
            case .empty:
                return String(localized: "订阅内容为空：请检查链接返回的内容。")
            case .unsupported:
                return String(localized: "订阅解析失败：请确认链接返回 Base64、Clash 或 Cairnet 订阅。")
            case .invalidURL:
                return String(localized: "订阅里的节点链接无效：请更换订阅链接。")
            case .invalidBase64:
                return String(localized: "订阅解析失败：Base64 内容无法解码，请更换订阅链接。")
            case .invalidYAML:
                return String(localized: "订阅解析失败：Clash 内容格式不正确，请更换订阅链接。")
            case .invalidJSON:
                return String(localized: "订阅解析失败：JSON 内容格式不正确，请更换订阅链接。")
            case let .invalidConfig(detail):
                let redacted = SubscriptionManager.redact(detail).trimmingCharacters(in: .whitespacesAndNewlines)
                let shown = redacted.isEmpty ? String(localized: "未知错误") : redacted
                return String(localized: "订阅配置生成失败：\(shown)。可先试高级里换 UA，或把这段文字发我。")
            }
        }
        if error is URLError {
            return String(localized: "网络连接失败：请检查网络或订阅地址后重试。")
        }
        let nsError = error as NSError
        if nsError.domain == "SubscriptionManager", [400, 401, 403].contains(nsError.code) {
            return String(localized: "链接可能已过期或被服务器拒绝。请重新复制订阅链接；如果 Safari 能打开，请把链接发我适配服务端。")
        }
        if nsError.domain == "SubscriptionManager", (400 ..< 600).contains(nsError.code) {
            return String(localized: "订阅地址返回 HTTP \(nsError.code)：请检查链接是否有效。")
        }
        return String(localized: "订阅导入失败：请检查链接后重试。")
    }

    static func connectionMessage(_ error: Error) -> String {
        let detail = SubscriptionManager.redact(error.localizedDescription)
        if detail.isEmpty {
            return String(localized: "连接失败：请点主页的连接按钮重试，或更换节点。")
        }
        return String(localized: "连接失败：请点主页的连接按钮重试，或更换节点。\n\(detail)")
    }

    static func importedButNotConnected() -> String {
        String(localized: "订阅已导入，但连接未成功。请在主页点“连接”重试。")
    }
}
