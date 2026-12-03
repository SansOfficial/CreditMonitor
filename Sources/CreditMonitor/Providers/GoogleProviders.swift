import Foundation

/// Gemini 和 Antigravity 的额度都来自 Antigravity 后端（cloudcode-pa fetchAvailableModels），
/// 每个模型带 quotaInfo。Google 自家模型（Google AI 订阅）算 Gemini，其它厂商模型算 Antigravity。
actor AntigravityClient {
    static let shared = AntigravityClient()

    struct Model {
        let id: String
        let name: String?
        let provider: String
        let remaining: Double
        let resetsAt: Date?
    }

    struct Result {
        let models: [Model]
        let plan: String?
    }

    // Antigravity 客户端自带的 OAuth 客户端（桌面应用类型，随 agy 分发）
    private static let clientID = "REDACTED"
    private static let clientSecret = "REDACTED"
    private static let tokenPath = "\(Paths.home)/.gemini/antigravity-cli/antigravity-oauth-token"

    private struct Unauthorized: Error {}

    private var refreshed: (token: String, expires: Date)?
    private var plan: String?
    private var inflight: Task<Result, Error>?
    private var cached: (at: Date, result: Result)?

    /// Gemini 和 Antigravity 同时刷新时只请求一次
    func fetch() async throws -> Result {
        if let c = cached, Date().timeIntervalSince(c.at) < 20 { return c.result }
        if let task = inflight { return try await task.value }
        let task = Task { try await self.load() }
        inflight = task
        defer { inflight = nil }
        let result = try await task.value
        cached = (Date(), result)
        return result
    }

    private func load() async throws -> Result {
        do {
            return try await load(token: accessToken(force: false))
        } catch is Unauthorized {
            do {
                return try await load(token: accessToken(force: true))
            } catch is Unauthorized {
                throw FetchError("Antigravity 登录已失效，运行一次 agy 重新登录")
            }
        }
    }

    private func load(token: String) async throws -> Result {
        if plan == nil {
            let info = try? await post("loadCodeAssist", token: token, body: [
                "metadata": ["ideType": "ANTIGRAVITY", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"],
            ])
            plan = ((info?["paidTier"] as? [String: Any])?["name"] as? String)
                ?? ((info?["currentTier"] as? [String: Any])?["name"] as? String)
        }
        let o = try await post("fetchAvailableModels", token: token, body: [:])
        let raw = o["models"] as? [String: [String: Any]] ?? [:]
        let models = raw.compactMap { id, m -> Model? in
            guard !id.hasPrefix("tab_"), let quota = m["quotaInfo"] as? [String: Any] else { return nil }
            // proto3 JSON 会省略 0 值：用完时 remainingFraction 不出现
            return Model(id: id, name: m["displayName"] as? String,
                         provider: m["modelProvider"] as? String ?? "",
                         remaining: clamp01(number(quota["remainingFraction"]) ?? 0),
                         resetsAt: DateParse.iso(quota["resetTime"] as? String))
        }
        return Result(models: models, plan: plan)
    }

    private func post(_ method: String, token: String, body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:\(method)")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("antigravity", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (code, data) = try await HTTP.send(req)
        if code == 401 { throw Unauthorized() }
        guard code == 200 else { throw HTTP.statusError(code) }
        return try HTTP.object(data)
    }

    /// 优先用 agy 写在本地的 access token；过期了用 refresh token 在内存里续期，不回写文件。
    private func accessToken(force: Bool) async throws -> String {
        guard let file = Paths.readJSON(Self.tokenPath), let token = file["token"] as? [String: Any] else {
            throw FetchError("没找到 Antigravity 登录信息，先运行 agy 登录")
        }
        if !force, let access = token["access_token"] as? String,
           let expiry = DateParse.iso(token["expiry"] as? String), expiry.timeIntervalSinceNow > 60 {
            return access
        }
        if !force, let r = refreshed, r.expires.timeIntervalSinceNow > 60 { return r.token }
        guard let refreshToken = token["refresh_token"] as? String else {
            throw FetchError("Antigravity 登录已失效，运行一次 agy 重新登录")
        }
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "client_secret", value: Self.clientSecret),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
        ]
        req.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (code, data) = try await HTTP.send(req)
        guard code == 200, let o = try? HTTP.object(data), let access = o["access_token"] as? String else {
            throw Unauthorized()
        }
        refreshed = (access, Date().addingTimeInterval(number(o["expires_in"]) ?? 3000))
        return access
    }
}

enum GoogleProviders {
    static func fetchGemini() async -> ProviderSnapshot {
        var snap = ProviderSnapshot(provider: .gemini)
        do {
            let result = try await AntigravityClient.shared.fetch()
            snap.plan = result.plan
            let google = result.models.filter { $0.provider == "MODEL_PROVIDER_GOOGLE" }
            guard !google.isEmpty else { throw FetchError("当前账号没有 Gemini 模型额度") }
            // 共用同一份额度的模型 remainingFraction 和 resetTime 相同，合成一个池
            let pools = Dictionary(grouping: google) { m in
                "\(Int((m.remaining * 10000).rounded()))|\(m.resetsAt?.timeIntervalSince1970 ?? 0)"
            }.values
            for pool in pools.sorted(by: { $0[0].remaining < $1[0].remaining }) {
                let first = pool[0]
                let label = pools.count == 1 ? "Gemini 模型"
                    : pool.compactMap(\.name).sorted().first ?? first.id
                snap.windows.append(QuotaWindow(label: label, remaining: first.remaining, resetsAt: first.resetsAt))
            }
            snap.finishWindows()
        } catch {
            snap.error = error.localizedDescription
        }
        return snap
    }

    static func fetchAntigravity() async -> ProviderSnapshot {
        var snap = ProviderSnapshot(provider: .antigravity)
        do {
            let result = try await AntigravityClient.shared.fetch()
            snap.plan = result.plan
            let others = result.models.filter { $0.provider != "MODEL_PROVIDER_GOOGLE" }
            guard !others.isEmpty else { throw FetchError("当前账号没有第三方模型额度") }
            for (provider, models) in Dictionary(grouping: others, by: \.provider).sorted(by: { $0.key < $1.key }) {
                let lowest = models.min { $0.remaining < $1.remaining }!
                snap.windows.append(QuotaWindow(label: providerLabel(provider), remaining: lowest.remaining,
                                                resetsAt: lowest.resetsAt))
            }
            snap.finishWindows()
        } catch {
            snap.error = error.localizedDescription
        }
        return snap
    }

    static func providerLabel(_ raw: String) -> String {
        switch raw {
        case "MODEL_PROVIDER_ANTHROPIC": return "Claude 模型"
        case "MODEL_PROVIDER_OPENAI": return "GPT 模型"
        default:
            let name = raw.replacingOccurrences(of: "MODEL_PROVIDER_", with: "").lowercased()
            return name.isEmpty ? "其它模型" : name.prefix(1).uppercased() + name.dropFirst() + " 模型"
        }
    }
}
