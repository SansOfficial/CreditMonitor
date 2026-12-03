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

    /// 主题色渐变，取自各家 App 图标；(位置 0...1, 颜色)
    var palette: [(CGFloat, CGColor)] {
        switch self {
        case .claude: [(0, hex(0xE8916B)), (1, hex(0xD2734D))]
        case .codex: [(0, hex(0x2BB2FF)), (0.55, hex(0x8FA8FF)), (1, hex(0xF39FD2))]
        case .gemini: [(0, hex(0x4285F4)), (0.55, hex(0x46A5F2)), (0.78, hex(0x27D387)), (0.9, hex(0xFFD53F)), (1, hex(0xFF8278))]
        case .antigravity: [(0, hex(0xEF5A3C)), (0.3, hex(0xF4B43C)), (0.62, hex(0x44C07A)), (1, hex(0x3D7BF7))]
        case .deepseek: [(0, hex(0x6A86FF)), (1, hex(0x4D6BFE))]
        }
    }

    /// 单色场合（文字、描边、光晕）用的代表色
    var cgColor: CGColor {
        switch self {
        case .claude: hex(0xD97757)
        case .codex: hex(0x4FB4FF)
        case .gemini: hex(0x4285F4)
        case .antigravity: hex(0x44C07A)
        case .deepseek: hex(0x4D6BFE)
        }
    }

    var color: Color { Color(cgColor: cgColor) }

    var gradient: Gradient {
        Gradient(stops: palette.map { .init(color: Color(cgColor: $0.1), location: $0.0) })
    }
}

private func hex(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: 1)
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
    /// 圆心放得下的余额，例如 ¥1504
    var balanceShort: String?
    var detail: String?
    /// 悬浮球外圈这一段的填充比例；nil 表示没有数据
    var ringFill: Double?
    var error: String?
    /// 本次刷新失败，展示的是上一次成功的数据
    var stale = false

    init(provider: ProviderID) { self.provider = provider }

    /// 悬停时圆心显示的读数：DeepSeek 显示余额，订阅显示剩余百分比
    var shortValue: String? {
        if provider == .deepseek, ringFill != nil { return balanceShort ?? balance }
        return ringFill.map { "\(Int(($0 * 100).rounded()))%" }
    }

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
        let s = until(date, now: now)
        return s == "马上" ? "即将重置" : s + "重置"
    }

    /// "38 分钟后" / "2 小时 5 分后" / "12月7日 13:59 "
    static func until(_ date: Date, now: Date = Date()) -> String {
        let s = date.timeIntervalSince(now)
        if s <= 0 { return "马上" }
        if s < 3600 { return "\(Int((s / 60).rounded(.up))) 分钟后" }
        if s < 86400 {
            let h = Int(s / 3600)
            let m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
            return m > 0 ? "\(h) 小时 \(m) 分后" : "\(h) 小时后"
        }
        return dayFormatter.string(from: date) + " "
    }

    static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }
}
