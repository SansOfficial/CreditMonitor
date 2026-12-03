import SwiftUI

struct DetailView: View {
    @ObservedObject var store: QuotaStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 12) {
                header
                ForEach(ProviderID.allCases) { p in
                    ProviderSection(provider: p, snapshot: store.snapshots[p], now: context.date)
                }
                footer
            }
            .padding(14)
            .frame(width: 380, alignment: .leading)
        }
        .background(VisualEffect().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .padding(8)
    }

    private var header: some View {
        HStack {
            Text("AI 额度").font(.system(size: 14, weight: .semibold))
            Spacer()
            Button {
                store.refreshNow()
            } label: {
                if store.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .frame(width: 18, height: 18)
            .help("立即刷新")
        }
    }

    private var footer: some View {
        Text(store.lastRefresh.map { "更新于 \(TimeText.clock($0)) · 每 5 分钟自动刷新" } ?? "正在读取…")
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
    }
}

struct ProviderSection: View {
    let provider: ProviderID
    let snapshot: ProviderSnapshot?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(provider.color).frame(width: 7, height: 7)
                Text(provider.title).font(.system(size: 13, weight: .semibold))
                if let plan = snapshot?.plan {
                    Text(plan)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.primary.opacity(0.07), in: Capsule())
                }
                Spacer()
                if let balance = snapshot?.balance {
                    Text(balance)
                        .font(.system(size: provider == .deepseek ? 14 : 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(provider == .deepseek ? .primary : .secondary)
                }
            }
            if let snapshot {
                ForEach(snapshot.windows) { w in
                    WindowRow(window: w, color: provider.color, now: now)
                }
                if let detail = snapshot.detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let error = snapshot.error {
                    Text(snapshot.stale ? "刷新失败（显示上次数据）：\(error)" : error)
                        .font(.system(size: 11))
                        .foregroundStyle(snapshot.stale ? Color.orange : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("读取中…").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
    }
}

struct WindowRow: View {
    let window: QuotaWindow
    let color: Color
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            Text(window.label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 74, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.08))
                    Capsule().fill(barColor).frame(width: max(0, geo.size.width * window.remaining))
                }
            }
            .frame(height: 6)
            Text("\(Int((window.remaining * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .frame(width: 34, alignment: .trailing)
            Text(TimeText.reset(window.resetsAt, now: now))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(width: 104, alignment: .trailing)
        }
    }

    private var barColor: Color {
        if window.remaining < 0.1 { return .red }
        if window.remaining < 0.3 { return .orange }
        return color
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
