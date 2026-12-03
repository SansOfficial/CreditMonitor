import Foundation

/// Antigravity 额度：调用 `agy -p /usage --output-format json`。
/// agy 按模型分组（Gemini、Claude/GPT 等）给出 5 小时和每周两个窗口，这里全部显示。
/// Google AI 订阅的 Gemini 额度也在这里：个人版 Gemini CLI 的订阅额度已并入 Antigravity。
/// 登录和续期都交给 agy 自己处理。
enum AntigravityProvider {
    struct Bucket {
        let window: String
        let name: String
        let remaining: Double
        let resetsAt: Date?
    }

    struct Group {
        let name: String
        let buckets: [Bucket]
    }

    private static let candidates = [
        "\(Paths.home)/.local/bin/agy",
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy",
    ]

    static func fetch() async -> ProviderSnapshot {
        var snap = ProviderSnapshot(provider: .antigravity)
        do {
            let groups = try await load()
            guard !groups.isEmpty else { throw FetchError("agy 没有返回额度数据") }
            // 只有一组时组名放在标签上，多组时写进每行
            if groups.count == 1 { snap.plan = groups[0].name }
            for g in groups {
                for b in g.buckets.sorted(by: { windowOrder($0.window) < windowOrder($1.window) }) {
                    let label = windowLabel(b)
                    snap.windows.append(QuotaWindow(label: groups.count == 1 ? label : "\(shortName(g.name)) \(label)",
                                                    remaining: b.remaining, resetsAt: b.resetsAt))
                }
            }
            guard !snap.windows.isEmpty else { throw FetchError("agy 没有返回额度数据") }
            snap.finishWindows()
        } catch {
            snap.error = error.localizedDescription
        }
        return snap
    }

    private static func load() async throws -> [Group] {
        guard let agy = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw FetchError("没找到 agy 命令行，先安装 Antigravity CLI 并登录")
        }
        let r = await Shell.runAsync(agy, ["-p", "/usage", "--output-format", "json"], timeout: 60)
        guard r.status == 0 else {
            if r.status == 2 { throw FetchError("agy 当前用 API key 登录，没有订阅额度可查") }
            let msg = r.stderr.split(separator: "\n").last.map(String.init) ?? "退出码 \(r.status)"
            if msg.contains("EOF") || msg.contains("Eligibility check failed") {
                throw FetchError("agy 连不上 Google 额度接口，检查网络或代理")
            }
            throw FetchError("agy /usage 失败：\(msg.replacingOccurrences(of: "error: ", with: ""))")
        }
        return try parse(Data(r.stdout.utf8))
    }

    static func parse(_ data: Data) throws -> [Group] {
        let o = try HTTP.object(data)
        guard let command = o["command"] as? [String: Any], let payload = command["data"] as? [String: Any],
              let groups = payload["groups"] as? [[String: Any]]
        else { throw FetchError("agy /usage 输出里没有额度数据") }
        return groups.map { g in
            let buckets = (g["buckets"] as? [[String: Any]] ?? []).map { b in
                // 没用过的额度 reset_time 是 1970-01-01，视为无重置时间
                let reset = DateParse.iso(b["reset_time"] as? String).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                return Bucket(window: b["window"] as? String ?? "", name: b["name"] as? String ?? "",
                              remaining: clamp01(number(b["remaining_fraction"]) ?? 0), resetsAt: reset)
            }
            return Group(name: g["name"] as? String ?? "", buckets: buckets)
        }
    }

    /// 分组名缩短后放在窗口标签前
    private static func shortName(_ group: String) -> String {
        switch group.lowercased() {
        case "gemini models": "Gemini"
        case "claude and gpt models": "Claude/GPT"
        default: group
        }
    }

    private static func windowOrder(_ window: String) -> Int {
        switch window {
        case "5h": 0
        case "daily": 1
        case "weekly": 2
        default: 3
        }
    }

    private static func windowLabel(_ b: Bucket) -> String {
        switch b.window {
        case "5h": "5 小时"
        case "daily": "1 天"
        case "weekly": "7 天"
        default: b.name.isEmpty ? b.window : b.name
        }
    }
}
