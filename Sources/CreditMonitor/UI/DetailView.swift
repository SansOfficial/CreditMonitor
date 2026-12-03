import SwiftUI

/// 点开组件后的详情面板：三张订阅卡片 + DeepSeek 钱包
struct DetailView: View {
    @ObservedObject var store: QuotaStore
    let pet: PetState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 12) {
                header
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        ProviderCard(provider: .claude, snapshot: store.snapshots[.claude], now: context.date)
                        ProviderCard(provider: .codex, snapshot: store.snapshots[.codex], now: context.date)
                    }
                    // Antigravity 有 Gemini 和 Claude/GPT 两组共四个窗口，占满一行
                    GridRow {
                        ProviderCard(provider: .antigravity, snapshot: store.snapshots[.antigravity], now: context.date)
                            .gridCellColumns(2)
                    }
                }
                WalletCard(snapshot: store.snapshots[.deepseek])
                footer
            }
            .padding(14)
            .frame(width: 404)
        }
        .background(NightSky())
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .padding(8)
    }

    private var header: some View {
        HStack(spacing: 12) {
            PetAvatar(store: store, pet: pet)
                .frame(width: 40, height: 40)
            SpeechBubble { SpeechText(text: store.speech, maxWidth: 260) }
            Spacer(minLength: 0)
            RefreshButton(refreshing: store.refreshing) { store.refreshNow() }
        }
    }

    private var footer: some View {
        HStack {
            Text(store.lastRefresh.map { "\(TimeText.clock($0)) 更新 · 每 5 分钟巡逻一次" } ?? "正在巡逻…")
            Spacer()
            Text("右键桌宠有更多选项")
        }
        .font(.system(size: 10, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.35))
    }
}

struct RefreshButton: View {
    let refreshing: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !refreshing)) { tl in
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .bold))
                    .rotationEffect(.degrees(refreshing ? tl.date.timeIntervalSinceReferenceDate * 360 : 0))
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 28, height: 28)
            .background(Circle().fill(.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .help("立即刷新")
    }
}

struct ProviderCard: View {
    let provider: ProviderID
    let snapshot: ProviderSnapshot?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                GaugeRing(fill: snapshot?.ringFill, provider: provider)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(snapshot?.plan ?? " ")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            if let s = snapshot {
                ForEach(s.windows) { w in
                    MiniBar(window: w, provider: provider, now: now)
                }
                if let balance = s.balance {
                    Text(balance)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                }
                if let error = s.error {
                    Text(s.stale ? "刷新失败，显示上次数据：\(error)" : error)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(s.stale ? Color.orange : Color(red: 1, green: 0.5, blue: 0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("读取中…")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CardBackground(color: provider.color))
    }
}

struct MiniBar: View {
    let window: QuotaWindow
    let provider: ProviderID
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(Int((window.remaining * 100).rounded()))%")
                    .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.08))
                    // 主题色渐变铺满整条，按剩余比例露出
                    Capsule()
                        .fill(LinearGradient(gradient: provider.gradient, startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width)
                        .mask(alignment: .leading) {
                            Capsule().frame(width: max(window.remaining > 0 ? 5 : 0, geo.size.width * window.remaining))
                        }
                        .shadow(color: tint.opacity(0.5), radius: 3)
                }
            }
            .frame(height: 5)
            if let reset = window.resetsAt, window.remaining < 0.995 {
                Text("\(TimeText.until(reset, now: now))回满")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.38))
            }
        }
    }

    private var tint: Color {
        if window.remaining < 0.1 { return Color(red: 1, green: 0.4, blue: 0.42) }
        if window.remaining < 0.3 { return .orange }
        return provider.color
    }
}

struct GaugeRing: View {
    let fill: Double?
    let provider: ProviderID

    var body: some View {
        let f = fill ?? 0
        let low = f < 0.1 && fill != nil
        let tint = low ? Color(red: 1, green: 0.4, blue: 0.42) : provider.color
        let ring = low ? AngularGradient(colors: [tint, tint], center: .center)
            : AngularGradient(gradient: provider.gradient, center: .center)
        ZStack {
            Circle().stroke(ring.opacity(0.18), lineWidth: 5).rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0, to: f)
                .stroke(ring, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.5), radius: 4)
            if let fill {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(Int((fill * 100).rounded()))")
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                    Text("%").font(.system(size: 8, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white)
            } else {
                Text("--").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .animation(.easeOut(duration: 0.6), value: f)
    }
}

struct WalletCard: View {
    let snapshot: ProviderSnapshot?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(gradient: ProviderID.deepseek.gradient,
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                Text("¥").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
            .shadow(color: ProviderID.deepseek.color.opacity(0.6), radius: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text("DeepSeek").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text(snapshot?.error ?? snapshot?.detail ?? "读取中…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(snapshot?.error != nil ? Color(red: 1, green: 0.5, blue: 0.5) : .white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 4) {
                Text(snapshot?.balance ?? "--")
                    .font(.system(size: 22, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                if let fill = snapshot?.ringFill {
                    let (label, tint) = status(fill)
                    Text(label)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint.opacity(0.16)))
                }
            }
        }
        .padding(12)
        .background(CardBackground(color: ProviderID.deepseek.color))
    }

    private func status(_ fill: Double) -> (String, Color) {
        if fill <= 0 { return ("已停用", Color(red: 1, green: 0.45, blue: 0.45)) }
        if fill < 1 { return ("余额告急", .orange) }
        return ("余额充足", Color(red: 0.4, green: 0.9, blue: 0.7))
    }
}

struct CardBackground: View {
    let color: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            shape.fill(.white.opacity(0.05))
            RadialGradient(colors: [color.opacity(0.32), .clear], center: .topLeading, startRadius: 0, endRadius: 150)
                .clipShape(shape)
            shape.strokeBorder(color.opacity(0.28), lineWidth: 1)
        }
    }
}

/// 深蓝夜空底色，带固定位置的星星
struct NightSky: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.09, green: 0.11, blue: 0.21), Color(red: 0.04, green: 0.05, blue: 0.11)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.55, green: 0.35, blue: 0.95).opacity(0.22), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 260)
            Canvas { ctx, size in
                var seed: UInt64 = 20261203
                func next() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                for _ in 0..<46 {
                    let p = CGPoint(x: next() * size.width, y: next() * size.height)
                    let r = 0.4 + next() * 0.9
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                             with: .color(.white.opacity(0.15 + next() * 0.35)))
                }
            }
        }
    }
}
