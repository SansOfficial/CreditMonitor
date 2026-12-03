import CryptoKit
import Foundation

/// Claude 订阅额度：读取 Claude Code 的 OAuth 凭证，调用 /api/oauth/usage。
/// 只读凭证、不自己续期：refresh token 会轮换，自己续期会把 Claude Code 的登录挤掉。
enum ClaudeProvider {
    struct Credential {
        let token: String
        let expiresAt: Date?
        let plan: String?
    }

    static func fetch() async -> ProviderSnapshot {
        var snap = ProviderSnapshot(provider: .claude)
        do {
            guard let cred = credentials().max(by: { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }) else {
                throw FetchError("没找到 Claude Code 登录信息，先在终端运行 claude 登录")
            }
            snap.plan = cred.plan
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
            req.setValue("Bearer \(cred.token)", forHTTPHeaderField: "Authorization")
            req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            req.setValue("claude-code/2.1.0", forHTTPHeaderField: "User-Agent")
            let (code, data) = try await HTTP.send(req)
            if code == 401 { throw FetchError("登录已过期，打开一次 Claude Code 会自动续期") }
            guard code == 200 else { throw HTTP.statusError(code) }
            let o = try HTTP.object(data)
            let windows: [(String, String)] = [
                ("five_hour", "5 小时"),
                ("seven_day", "7 天"),
                ("seven_day_opus", "7 天 Opus"),
                ("seven_day_sonnet", "7 天 Sonnet"),
            ]
            for (key, label) in windows {
                guard let w = o[key] as? [String: Any], let used = number(w["utilization"]) else { continue }
                snap.windows.append(QuotaWindow(label: label, remaining: clamp01(1 - used / 100),
                                                resetsAt: DateParse.iso(w["resets_at"] as? String)))
            }
            guard !snap.windows.isEmpty else { throw FetchError("返回里没有额度数据") }
            snap.finishWindows()
        } catch {
            snap.error = error.localizedDescription
        }
        return snap
    }

    /// Claude Code 把凭证存在钥匙串 "Claude Code-credentials"；设置了 CLAUDE_CONFIG_DIR 时
    /// 服务名会带上配置目录 sha256 的前 8 位。各个已知配置目录都试一遍。
    static func credentials() -> [Credential] {
        var dirs = ["\(Paths.home)/.claude"]
        let profiles = "\(Paths.home)/.super.engineering/profiles/claude"
        if let items = try? FileManager.default.contentsOfDirectory(atPath: profiles) {
            dirs += items.filter { !$0.hasPrefix(".") }.map { "\(profiles)/\($0)" }
        }
        let services = ["Claude Code-credentials"] + dirs.map { "Claude Code-credentials-" + sha8($0) }
        var result = services.compactMap { Keychain.read(service: $0).flatMap(parse) }
        for dir in dirs {
            if let d = FileManager.default.contents(atPath: "\(dir)/.credentials.json"),
               let c = parse(String(decoding: d, as: UTF8.self)) {
                result.append(c)
            }
        }
        return result
    }

    static func parse(_ raw: String) -> Credential? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let oauth = o["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty
        else { return nil }
        let expires = number(oauth["expiresAt"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        return Credential(token: token, expiresAt: expires,
                          plan: planName(subscription: oauth["subscriptionType"] as? String,
                                         tier: oauth["rateLimitTier"] as? String))
    }

    static func planName(subscription: String?, tier: String?) -> String? {
        let t = tier?.lowercased() ?? ""
        if t.contains("max_20x") { return "Max 20x" }
        if t.contains("max_5x") { return "Max 5x" }
        guard let s = subscription, !s.isEmpty else { return nil }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private static func sha8(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(8).description
    }
}
