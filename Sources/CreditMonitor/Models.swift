import SwiftUI

enum ProviderID: String, CaseIterable, Identifiable {
    case claude, codex, gemini, antigravity, deepseek

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        case .antigravity: "Antigravity"
        case .deepseek: "DeepSeek"
        }
    }

    var color: Color {
        switch self {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: Color(red: 0.06, green: 0.64, blue: 0.50)
        case .gemini: Color(red: 0.20, green: 0.63, blue: 0.96)
        case .antigravity: Color(red: 0.63, green: 0.42, blue: 0.92)
        case .deepseek: Color(red: 0.30, green: 0.36, blue: 1.00)
        }
    }
}

struct QuotaWindow: Identifiable, Hashable {
    var id: String { label }
    var label: String
    /// 剩余比例 0...1
    var remaining: Double
    var resetsAt: Date?
}

struct ProviderSnapshot {
    var provider: ProviderID
    var plan: String?
    var windows: [QuotaWindow] = []
    /// 余额类展示（DeepSeek 余额、Codex credits）
    var balance: String?
    var detail: String?
    /// 悬浮球外圈这一段的填充比例；nil 表示没有数据
    var ringFill: Double?
    var error: String?
    /// 本次刷新失败，展示的是上一次成功的数据
    var stale = false

    init(provider: ProviderID) { self.provider = provider }

    mutating func finishWindows() {
        ringFill = windows.map(\.remaining).min()
    }
}

struct FetchError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }

func number(_ any: Any?) -> Double? {
    switch any {
    case let n as NSNumber: n.doubleValue
    case let s as String: Double(s)
    default: nil
    }
}

enum DateParse {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// 兼容 "2026-12-03T05:30:00.396451+00:00" 这类 6 位小数秒
    static func iso(_ raw: String?) -> Date? {
        guard var s = raw, !s.isEmpty else { return nil }
        if let dot = s.firstIndex(of: ".") {
            let fracStart = s.index(after: dot)
            let fracEnd = s[fracStart...].firstIndex(where: { !$0.isNumber }) ?? s.endIndex
            let frac = String(s[fracStart..<fracEnd].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            s = String(s[..<dot]) + "." + frac + String(s[fracEnd...])
        }
        return withFraction.date(from: s) ?? plain.date(from: s)
    }
}

enum TimeText {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()
    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static func reset(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let s = date.timeIntervalSince(now)
        if s <= 0 { return "即将重置" }
        if s < 3600 { return "\(Int((s / 60).rounded(.up))) 分钟后重置" }
        if s < 86400 {
            let h = Int(s / 3600)
            let m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
            return m > 0 ? "\(h) 小时 \(m) 分后重置" : "\(h) 小时后重置"
        }
        return dayFormatter.string(from: date) + " 重置"
    }

    static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }
}
