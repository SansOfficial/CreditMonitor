import AppKit
import Combine

enum Mood {
    case happy, neutral, sad, unknown
}

/// 桌宠主动冒出来的一句话（额度跌破或回满时）
struct Announcement: Equatable {
    let id = UUID()
    let text: String
}

@MainActor
final class QuotaStore: ObservableObject {
    static let interval: TimeInterval = 300

    @Published private(set) var snapshots: [ProviderID: ProviderSnapshot] = [:]
    @Published private(set) var refreshing = false
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var announcement: Announcement?

    private var timer: Timer?

    func start() {
        refreshNow()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
    }

    func refreshIfStale(_ age: TimeInterval = 60) {
        if let last = lastRefresh, Date().timeIntervalSince(last) < age { return }
        refreshNow()
    }

    func refreshNow() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            let results = await Self.fetchAll()
            let before = snapshots
            for r in results { apply(r) }
            if lastRefresh != nil, let text = Self.announce(before: before, after: snapshots) {
                announcement = Announcement(text: text)
            }
            lastRefresh = Date()
            refreshing = false
        }
    }

    nonisolated static func fetchAll() async -> [ProviderSnapshot] {
        async let claude = ClaudeProvider.fetch()
        async let codex = CodexProvider.fetch()
        async let gemini = GoogleProviders.fetchGemini()
        async let antigravity = GoogleProviders.fetchAntigravity()
        async let deepseek = DeepSeekProvider.fetch()
        return await [claude, codex, gemini, antigravity, deepseek]
    }

    /// 刷新失败时保留上一次成功的数据，标记为过期并带上错误原因
    private func apply(_ new: ProviderSnapshot) {
        if new.error != nil, var old = snapshots[new.provider], old.ringFill != nil {
            old.error = new.error
            old.stale = true
            snapshots[new.provider] = old
        } else {
            snapshots[new.provider] = new
        }
    }

    // MARK: - 桌宠的状态和台词

    /// 最紧张那家的剩余比例，决定表情
    var lowest: Double? { snapshots.values.compactMap(\.ringFill).min() }

    /// 各家剩余比例的平均值，决定能量液高度
    var average: Double? {
        let fills = snapshots.values.compactMap(\.ringFill)
        return fills.isEmpty ? nil : fills.reduce(0, +) / Double(fills.count)
    }

    var mood: Mood {
        guard let lowest else { return .unknown }
        if lowest >= 0.5 { return .happy }
        if lowest >= 0.15 { return .neutral }
        return .sad
    }

    /// 一句话说清现在最要紧的事
    var speech: String {
        if snapshots.isEmpty { return "正在帮你查各家额度…" }
        let ranked = snapshots.values.filter { $0.ringFill != nil }.sorted { $0.ringFill! < $1.ringFill! }
        if let s = ranked.first, let fill = s.ringFill {
            let name = s.provider.title
            if s.provider == .deepseek, fill < 0.5 {
                return fill <= 0 ? "DeepSeek 余额用完了，API 已停用" : "DeepSeek 只剩 \(s.balance ?? "")，该充值啦"
            }
            let tightest = s.windows.min { $0.remaining < $1.remaining }
            let back = tightest?.resetsAt.map { "，\(TimeText.until($0))回血" } ?? ""
            if fill < 0.05 { return "\(name) \(tightest?.label ?? "")额度见底了\(back)" }
            if fill < 0.2 { return "\(name) 只剩 \(Self.percent(fill))，省着点用\(back)" }
            if fill < 0.5 { return "\(name) 还剩 \(Self.percent(fill))，悠着点～" }
        }
        if let broken = ProviderID.allCases.first(where: { snapshots[$0]?.error != nil }) {
            return "\(broken.title) 刷新出了点问题，点我看看"
        }
        return "各家额度都很充裕，放心冲！"
    }

    private static func announce(before: [ProviderID: ProviderSnapshot], after: [ProviderID: ProviderSnapshot]) -> String? {
        for p in ProviderID.allCases {
            guard let new = after[p], !new.stale, let n = new.ringFill, let o = before[p]?.ringFill else { continue }
            if o >= 0.2, n < 0.2 {
                return p == .deepseek ? "DeepSeek 余额快用完了，记得充值" : "\(p.title) 只剩 \(percent(n)) 了，省着点用～"
            }
            if o < 0.5, n >= 0.95 { return "\(p.title) 额度回满啦，冲！" }
        }
        return nil
    }

    private static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}
