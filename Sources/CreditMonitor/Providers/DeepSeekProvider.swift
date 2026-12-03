import Foundation

/// DeepSeek API 余额：key 存在本机钥匙串（右键悬浮球设置），没有时退回读 opencode 的配置。
enum DeepSeekProvider {
    static let keychainService = "CreditMonitor.DeepSeek"
    static let keychainAccount = "api-key"
    /// 低于这个余额（元/美元）显示为告急
    static let lowBalance = 10.0

    static func apiKey() -> String? {
        if let k = Keychain.read(service: keychainService, account: keychainAccount) { return k }
        let opencode = Paths.readJSON("\(Paths.home)/.local/share/opencode/auth.json")
        return (opencode?["deepseek"] as? [String: Any])?["key"] as? String
    }

    static func fetch() async -> ProviderSnapshot {
        var snap = ProviderSnapshot(provider: .deepseek)
        do {
            guard let key = apiKey(), !key.isEmpty else {
                throw FetchError("还没设置 API Key：右键悬浮球 → 设置 DeepSeek API Key")
            }
            var req = URLRequest(url: URL(string: "https://api.deepseek.com/user/balance")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (code, data) = try await HTTP.send(req)
            if code == 401 { throw FetchError("API Key 无效：右键悬浮球 → 设置 DeepSeek API Key") }
            guard code == 200 else { throw HTTP.statusError(code) }
            let o = try HTTP.object(data)
            let infos = o["balance_infos"] as? [[String: Any]] ?? []
            guard let info = infos.first(where: { $0["currency"] as? String == "CNY" }) ?? infos.first,
                  let total = number(info["total_balance"])
            else { throw FetchError("返回里没有余额数据") }
            let symbol = info["currency"] as? String == "USD" ? "$" : "¥"
            func money(_ v: Any?) -> String { symbol + String(format: "%.2f", number(v) ?? 0) }
            snap.balance = money(info["total_balance"])
            snap.balanceShort = symbol + (total >= 100 ? String(format: "%.0f", total) : String(format: "%.1f", total))
            snap.detail = "充值 \(money(info["topped_up_balance"])) · 赠送 \(money(info["granted_balance"]))"
            let available = o["is_available"] as? Bool ?? (total > 0)
            if !available { snap.detail = "余额不足，API 已不可用" }
            snap.ringFill = available ? clamp01(max(0.05, total / lowBalance)) : 0
        } catch {
            snap.error = error.localizedDescription
        }
        return snap
    }
}
