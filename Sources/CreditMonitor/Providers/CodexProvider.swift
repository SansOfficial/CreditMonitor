import Foundation

/// Codex（ChatGPT 订阅）额度：读取 ~/.codex/auth.json，调用 chatgpt.com 的 wham/usage。
/// 同样只读凭证、不自己续期。
enum CodexProvider {
    static func fetch() async -> ProviderSnapshot {
        var snap = ProviderSnapshot(provider: .codex)
        do {
            guard let auth = Paths.readJSON("\(Paths.home)/.codex/auth.json"),
                  let tokens = auth["tokens"] as? [String: Any],
                  let token = tokens["access_token"] as? String, !token.isEmpty
            else { throw FetchError("没找到 Codex 登录信息，先运行 codex login") }

            var req = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let account = tokens["account_id"] as? String {
                req.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
            }
            req.setValue("codex_cli_rs", forHTTPHeaderField: "User-Agent")
            let (code, data) = try await HTTP.send(req)
            if code == 401 || code == 403 { throw FetchError("登录已过期，运行一次 codex 会自动续期") }
            guard code == 200 else { throw HTTP.statusError(code) }
            let o = try HTTP.object(data)

            if let plan = o["plan_type"] as? String, !plan.isEmpty {
                snap.plan = plan.prefix(1).uppercased() + plan.dropFirst()
            }
            let limits = o["rate_limit"] as? [String: Any] ?? [:]
            for key in ["primary_window", "secondary_window"] {
                guard let w = limits[key] as? [String: Any], let used = number(w["used_percent"]) else { continue }
                snap.windows.append(QuotaWindow(
                    label: windowLabel(number(w["limit_window_seconds"])),
                    remaining: clamp01(1 - used / 100),
                    resetsAt: number(w["reset_at"]).map { Date(timeIntervalSince1970: $0) }))
            }
            guard !snap.windows.isEmpty else { throw FetchError("返回里没有额度数据") }
            snap.finishWindows()

            if let credits = o["credits"] as? [String: Any],
               credits["has_credits"] as? Bool == true, credits["unlimited"] as? Bool != true,
               let balance = number(credits["balance"]), balance > 0 {
                snap.balance = "Credits " + balance.formatted(.number.precision(.fractionLength(0)))
            }
        } catch {
            snap.error = error.localizedDescription
        }
        return snap
    }

    static func windowLabel(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "额度" }
        let hours = seconds / 3600
        if hours < 24 { return "\(Int(hours.rounded())) 小时" }
        return "\(Int((hours / 24).rounded())) 天"
    }
}
