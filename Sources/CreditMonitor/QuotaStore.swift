import AppKit
import Combine

enum Mood {
    case happy, neutral, sad, unknown
}

@MainActor
final class QuotaStore: ObservableObject {
    static let interval: TimeInterval = 300

    @Published private(set) var snapshots: [ProviderID: ProviderSnapshot] = [:]
    @Published private(set) var refreshing = false
    @Published private(set) var lastRefresh: Date?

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
            for r in results { apply(r) }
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

    var mood: Mood {
        guard let lowest = snapshots.values.compactMap(\.ringFill).min() else { return .unknown }
        if lowest >= 0.5 { return .happy }
        if lowest >= 0.15 { return .neutral }
        return .sad
    }
}
