import SwiftUI

/// 桌宠本体：外圈按 Claude/Codex/Gemini/Antigravity/DeepSeek 顺时针分成 5 段，
/// 每段填充 = 该家剩余额度；中间的小脸按最紧张的那家变表情。
struct BallView: View {
    @ObservedObject var store: QuotaStore
    @Environment(\.colorScheme) private var scheme
    @State private var blinking = false
    @State private var bounce = false

    static let diameter: CGFloat = 64
    private let ringWidth: CGFloat = 5
    private let blinkTimer = Timer.publish(every: 4.2, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            ring
            Circle()
                .fill(LinearGradient(colors: bodyColors, startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.white.opacity(scheme == .dark ? 0.08 : 0.6), lineWidth: 1))
                .padding(ringWidth + 3)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            face
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .scaleEffect(bounce ? 1.06 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: bounce)
        .padding(10)
        .onReceive(blinkTimer) { _ in blink() }
        .onChange(of: store.refreshing) { _, refreshing in
            guard !refreshing else { return }
            bounce = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { bounce = false }
        }
    }

    private var ring: some View {
        let providers = ProviderID.allCases
        let n = Double(providers.count)
        let gap = 0.03
        return ZStack {
            ForEach(Array(providers.enumerated()), id: \.element) { i, p in
                let start = Double(i) / n + gap / 2
                let end = Double(i + 1) / n - gap / 2
                let fill = store.snapshots[p]?.ringFill ?? 0
                Circle()
                    .trim(from: start, to: end)
                    .stroke(p.color.opacity(0.2), style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                Circle()
                    .trim(from: start, to: start + (end - start) * fill)
                    .stroke(fill < 0.1 ? Color.red : p.color, style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                    .animation(.easeOut(duration: 0.6), value: fill)
            }
        }
        .rotationEffect(.degrees(-90))
        .padding(ringWidth / 2)
    }

    private var face: some View {
        let mood = store.mood
        let ink = scheme == .dark ? Color.white.opacity(0.9) : Color(white: 0.18)
        return VStack(spacing: 4) {
            HStack(spacing: 11) {
                ForEach(0..<2) { _ in
                    Capsule().fill(ink).frame(width: 5, height: blinking ? 1.2 : 7)
                }
            }
            .frame(height: 7)
            ZStack {
                if mood == .happy {
                    HStack(spacing: 22) {
                        ForEach(0..<2) { _ in
                            Ellipse().fill(Color.pink.opacity(0.35)).frame(width: 7, height: 4)
                        }
                    }
                    .offset(y: -3)
                }
                Mouth(curve: mouthCurve(mood))
                    .stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 13, height: 6)
            }
            .frame(height: 8)
        }
        .offset(y: 1)
    }

    private var bodyColors: [Color] {
        scheme == .dark
            ? [Color(white: 0.27), Color(white: 0.17)]
            : [Color(white: 1.0), Color(red: 0.91, green: 0.92, blue: 0.95)]
    }

    private func mouthCurve(_ mood: Mood) -> CGFloat {
        switch mood {
        case .happy: 1
        case .neutral: 0.15
        case .sad: -0.9
        case .unknown: 0
        }
    }

    private func blink() {
        withAnimation(.easeInOut(duration: 0.08)) { blinking = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.easeInOut(duration: 0.08)) { blinking = false }
        }
    }
}

/// 嘴：curve > 0 上扬（笑），< 0 下撇
struct Mouth: Shape {
    var curve: CGFloat

    var animatableData: CGFloat {
        get { curve }
        set { curve = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let mid = rect.midY - curve * rect.height / 2
        p.move(to: CGPoint(x: rect.minX, y: mid))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: mid),
                       control: CGPoint(x: rect.midX, y: mid + curve * rect.height * 1.6))
        return p
    }
}
