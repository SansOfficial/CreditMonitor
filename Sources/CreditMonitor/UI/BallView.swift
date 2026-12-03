import SwiftUI

/// 桌宠窗口边长；球体和卫星轨道都按它缩放
enum BallMetrics {
    static let size: CGFloat = 92
}

/// 桌宠说的话：深色气泡，尾巴指向球
struct SpeechBubble: View {
    let text: String
    /// 尾巴在哪一侧
    var tail: HorizontalEdge = .leading
    var maxWidth: CGFloat = 230

    static let fill = Color(red: 0.13, green: 0.16, blue: 0.28)

    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: maxWidth, alignment: .leading)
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

/// 悬浮在球旁边的气泡窗口内容
struct BubbleView: View {
    let text: String
    let tail: HorizontalEdge

    var body: some View {
        SpeechBubble(text: text, tail: tail)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            .padding(10)
            .fixedSize()
    }
}
