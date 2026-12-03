import SwiftUI

/// 桌面组件窗口边长；刻度环按它缩放
enum BallMetrics {
    static let size: CGFloat = 92
}

/// 深色对话气泡，尾巴指向组件
struct SpeechBubble<Content: View>: View {
    /// 尾巴在哪一侧
    var tail: HorizontalEdge = .leading
    @ViewBuilder var content: Content

    static var fill: Color { Color(red: 0.13, green: 0.16, blue: 0.28) }

    var body: some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Self.fill))
            .background(alignment: tail == .leading ? .leading : .trailing) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Self.fill)
                    .frame(width: 10, height: 10)
                    .rotationEffect(.degrees(45))
                    .offset(x: tail == .leading ? -4 : 4)
            }
    }
}

/// 桌宠说的一句话
struct SpeechText: View {
    let text: String
    var maxWidth: CGFloat = 230

    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: maxWidth, alignment: .leading)
    }
}

/// 悬浮在组件旁边的一句话（额度跌破或回满时的提醒）
struct BubbleView: View {
    let text: String
    let tail: HorizontalEdge

    var body: some View {
        SpeechBubble(tail: tail) { SpeechText(text: text) }
            .bubbleChrome()
    }
}

/// 悬停在某一段上时，只显示这一家的详情
struct ProviderBubble: View {
    let provider: ProviderID
    let snapshot: ProviderSnapshot?
    let tail: HorizontalEdge

    var body: some View {
        SpeechBubble(tail: tail) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(provider.color).frame(width: 6, height: 13)
                    Text(provider.title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if let plan = snapshot?.plan {
                        Text(plan)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let balance = snapshot?.balance {
                        Text(balance)
                            .font(.system(size: 13, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }
                if let s = snapshot {
                    ForEach(s.windows) { w in
                        HStack(spacing: 8) {
                            Text(w.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .frame(width: 48, alignment: .leading)
                            Text("\(Int((w.remaining * 100).rounded()))%")
                                .font(.system(size: 12, weight: .heavy, design: .rounded).monospacedDigit())
                                .foregroundStyle(w.remaining < 0.1 ? Color(red: 1, green: 0.45, blue: 0.45) : .white)
                                .frame(width: 40, alignment: .trailing)
                            Spacer(minLength: 8)
                            if let reset = w.resetsAt, w.remaining < 0.995 {
                                Text("\(TimeText.until(reset))回满")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }
                    }
                    if let detail = s.detail {
                        Text(detail).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                    }
                    if let error = s.error {
                        Text(s.stale ? "刷新失败，显示上次数据：\(error)" : error)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(s.stale ? Color.orange : Color(red: 1, green: 0.5, blue: 0.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("读取中…").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: 220, alignment: .leading)
        }
        .bubbleChrome()
    }
}

private extension View {
    /// 气泡窗口统一的描边、投影和留白
    func bubbleChrome() -> some View {
        overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            .padding(10)
            .fixedSize()
    }
}
