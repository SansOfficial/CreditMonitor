import AppKit

// `CreditMonitor --probe`：不开界面，把各家额度读一遍打印出来，用来排查凭证和接口
if CommandLine.arguments.contains("--probe") {
    Task {
        for s in await QuotaStore.fetchAll() {
            var line = "[\(s.provider.title)]"
            if let plan = s.plan { line += " \(plan)" }
            if let balance = s.balance { line += " \(balance)" }
            if let detail = s.detail { line += " (\(detail))" }
            if let ring = s.ringFill { line += " ring=\(Int(ring * 100))%" }
            if let error = s.error { line += " ERROR: \(error)" }
            print(line)
            for w in s.windows {
                print("    \(w.label): 剩 \(Int((w.remaining * 100).rounded()))%  \(TimeText.reset(w.resetsAt))")
            }
        }
        exit(0)
    }
    dispatchMain()
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
