import SwiftUI

/// 桌宠窗口边长；球体按它缩放
enum BallMetrics {
    static let size: CGFloat = 92
}

/// 深色对话气泡，尾巴指向桌宠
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

/// 悬停气泡里每家一行：颜色和球里能量柱对应
struct BubbleRow: Identifiable {
    let provider: ProviderID
    let value: String
    let low: Bool
    var id: ProviderID { provider }
}

/// 悬浮在球旁边的气泡窗口内容；rows 为空时只说一句话
struct BubbleView: View {
    let text: String
    var rows: [BubbleRow] = []
    let tail: HorizontalEdge

    var body: some View {
        SpeechBubble(tail: tail) {
            VStack(alignment: .leading, spacing: 7) {
                if rows.isEmpty {
                    SpeechText(text: text)
                } else {
                    // 固定宽度，窗口才能算准折行后的高度
                    Text(text)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 200, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                    VStack(spacing: 4) {
                        ForEach(rows) { row in
                            HStack(spacing: 7) {
                                RoundedRectangle(cornerRadius: 2).fill(row.provider.color).frame(width: 6, height: 12)
                                Text(row.provider.title)
                                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.8))
                                Spacer(minLength: 12)
                                Text(row.value)
                                    .font(.system(size: 11.5, weight: .heavy, design: .rounded).monospacedDigit())
                                    .foregroundStyle(row.low ? Color(red: 1, green: 0.45, blue: 0.45) : .white)
                            }
                        }
                    }
                    .frame(width: 200)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
        .padding(10)
        .fixedSize()
    }
}
