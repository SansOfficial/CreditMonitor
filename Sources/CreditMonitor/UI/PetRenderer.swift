import AppKit
import QuartzCore
import SwiftUI

/// 桌面组件的共享状态：圆心位置（算悬停在哪一段）、悬停的那家、最近一次被点的时间（轻微回弹）
@MainActor
final class PetState {
    var center: CGPoint = .zero
    var hovered: ProviderID?
    var pokeTime: Date = .distantPast

    func poke() { pokeTime = Date() }
}

/// 五段刻度环的几何：按组件边长等比缩放，悬停判断和绘制共用
enum RingGeometry {
    static let outer: CGFloat = 0.43
    static let inner: CGFloat = 0.26
    static let gapDegrees: CGFloat = 3.5

    /// 屏幕坐标（y 向上）下，点相对圆心落在哪一段；圆心和环外返回 nil
    static func provider(at point: CGPoint, center: CGPoint, size: CGFloat) -> ProviderID? {
        let dx = point.x - center.x, dy = point.y - center.y
        let r = hypot(dx, dy)
        guard r >= size * inner - 2, r <= size * outer + 5 else { return nil }
        var angle = atan2(dx, dy)  // 0 在 12 点方向，顺时针增大
        if angle < 0 { angle += 2 * .pi }
        let all = ProviderID.allCases
        let index = min(all.count - 1, Int(angle / (2 * .pi / CGFloat(all.count))))
        return all[index]
    }
}

struct PetParams {
    /// 每家一段，从 12 点起顺时针；fill 为剩余比例，nil 表示没有数据
    var segments: [(color: CGColor, fill: Double?)]
    var hovered: Int?
    /// 悬停时圆心显示的读数
    var centerText: (text: String, color: CGColor)?
    var refreshing: Bool
    var time: Double
    var sincePoke: Double
    /// 桌面上的本体带投影；面板头像不带
    var onDesktop: Bool

    /// 除时间外的画面内容，用来判断要不要重绘
    var signature: String {
        let fills = segments.map { $0.fill.map { String(format: "%.3f", $0) } ?? "-" }.joined(separator: ",")
        return "\(fills)|\(hovered ?? -1)|\(centerText?.text ?? "")|\(refreshing)"
    }

    @MainActor
    static func make(store: QuotaStore, pet: PetState, onDesktop: Bool) -> PetParams {
        let now = Date()
        let all = ProviderID.allCases
        let hovered = onDesktop ? pet.hovered : nil
        var center: (String, CGColor)?
        if let p = hovered {
            center = (store.snapshots[p]?.shortValue ?? "--", p.cgColor)
        }
        return PetParams(
            segments: all.map { ($0.cgColor, store.snapshots[$0]?.ringFill) },
            hovered: hovered.flatMap { all.firstIndex(of: $0) },
            centerText: center,
            refreshing: store.refreshing,
            time: now.timeIntervalSinceReferenceDate,
            sincePoke: now.timeIntervalSince(pet.pokeTime),
            onDesktop: onDesktop)
    }
}

/// 用 CoreGraphics 画组件，display link 驱动；只在内容变化或有动画时重绘，窗口被遮挡或隐藏时不画。
@MainActor
final class PetView: NSView {
    private let params: () -> PetParams
    private var link: CADisplayLink?
    private var lastSignature = ""

    init(params: @escaping () -> PetParams) {
        self.params = params
        super.init(frame: .zero)
        // 固定 8 位图层：默认在 HDR 屏上会用 16 位浮点缓冲，CoreGraphics 绘制慢好几倍
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.contentsFormat = .RGBA8Uint
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// 鼠标事件交给外层容器
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = Self.idleRate
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// 静止时每秒检查 10 次有没有变化；有动画（回弹、刷新转圈）时 30 帧
    private static let idleRate = CAFrameRateRange(minimum: 8, maximum: 10, preferred: 10)
    private static let animatingRate = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)

    @objc private func tick() {
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { return }
        let p = params()
        let animating = p.refreshing || p.sincePoke < 0.8
        link?.preferredFrameRateRange = animating ? Self.animatingRate : Self.idleRate
        if animating || p.signature != lastSignature {
            lastSignature = p.signature
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PetRenderer.draw(ctx, size: bounds.size, params())
    }
}

/// 在 SwiftUI 里嵌一个刻度环（详情面板头像）
struct PetAvatar: NSViewRepresentable {
    let store: QuotaStore
    let pet: PetState

    func makeNSView(context: Context) -> PetView {
        PetView { [store, pet] in PetParams.make(store: store, pet: pet, onDesktop: false) }
    }

    func updateNSView(_ nsView: PetView, context: Context) {}
}

/// 五段刻度环：圆环等分五段，从 12 点起顺时针是 Claude、Codex、Gemini、Antigravity、DeepSeek，
/// 每段按剩余比例顺时针填色，段内有 25/50/75% 刻度；不足 10% 的段描边并亮红点
enum PetRenderer {
    static func draw(_ ctx: CGContext, size: CGSize, _ p: PetParams) {
        let S = min(size.width, size.height)
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let k = S / 92

        if p.onDesktop {
            let shadow = CGRect(x: c.x - S * 0.36, y: c.y + S * 0.40, width: S * 0.72, height: S * 0.08)
            ctx.fillRadial(CGPath(ellipseIn: shadow, transform: nil), colors: [gray(0, 0.3), gray(0, 0)],
                           center: CGPoint(x: shadow.midX, y: shadow.midY), radius: S * 0.36)
        }

        ctx.saveGState()
        // 点击或刷新完成时轻轻弹一下
        let bounce = p.sincePoke < 0.8 ? 1 + CGFloat(sin(p.sincePoke * 14) * exp(-p.sincePoke * 5)) * 0.06 : 1
        ctx.translateBy(x: c.x, y: c.y)
        ctx.scaleBy(x: bounce, y: bounce)
        ctx.translateBy(x: -c.x, y: -c.y)

        // 底盘
        let bezelR = p.onDesktop ? S * 0.47 : S * 0.5
        ctx.fill(circle(c, bezelR), rgb(0.13, 0.15, 0.17))
        ctx.stroke(circle(c, bezelR - 0.6 * k), gray(1, 0.22), width: 1.2 * k)

        let rOut = S * RingGeometry.outer, rIn = S * RingGeometry.inner
        let n = p.segments.count
        let span = 2 * CGFloat.pi / CGFloat(n)
        let gap = RingGeometry.gapDegrees * .pi / 180

        for (i, seg) in p.segments.enumerated() {
            let start = -CGFloat.pi / 2 + CGFloat(i) * span + gap / 2
            let end = start + span - gap
            let isHovered = p.hovered == i
            let dimmed = p.hovered != nil && !isHovered
            let outer = isHovered ? rOut + 3 * k : rOut
            let alpha: CGFloat = dimmed ? 0.35 : 1
            let full = sector(c, rIn, outer, start, end)

            guard let fill = seg.fill else {
                ctx.fill(full, gray(0.5, 0.25 * alpha))
                ctx.stroke(full, gray(0.6, 0.6 * alpha), width: 1 * k, dash: [2 * k, 2 * k], cap: .butt)
                continue
            }
            ctx.fill(full, seg.color.copy(alpha: 0.22 * alpha)!)
            if fill > 0 {
                ctx.fill(sector(c, rIn, outer, start, start + (end - start) * CGFloat(min(1, fill))),
                         seg.color.copy(alpha: alpha)!)
            }
            // 25/50/75% 刻度
            for q in 1...3 {
                let a = start + (end - start) * CGFloat(q) / 4
                ctx.stroke(line(CGPoint(x: c.x + (outer - 5 * k) * cos(a), y: c.y + (outer - 5 * k) * sin(a)),
                                CGPoint(x: c.x + outer * cos(a), y: c.y + outer * sin(a))),
                           rgb(0.13, 0.15, 0.17, 0.85), width: 1.3 * k, cap: .butt)
            }
            if fill < 0.1 {
                ctx.stroke(full, seg.color.copy(alpha: alpha)!, width: 1.4 * k)
                let mid = (start + end) / 2, rm = (rIn + outer) / 2
                let dot = CGPoint(x: c.x + rm * cos(mid), y: c.y + rm * sin(mid))
                ctx.fill(circle(dot, 3.6 * k), gray(1, 0.9 * alpha))
                ctx.fill(circle(dot, 2.7 * k), rgb(0.95, 0.30, 0.30, alpha))
            }
        }

        // 圆心
        ctx.fill(circle(c, rIn - 3 * k), rgb(0.10, 0.11, 0.13))
        if let center = p.centerText {
            drawCenterText(center.text, color: center.color, center: c, maxWidth: (rIn - 4 * k) * 2, k: k)
        } else if p.refreshing {
            let a = CGFloat(p.time * 5)
            let arc = CGMutablePath()
            arc.addArc(center: c, radius: rIn * 0.45, startAngle: a, endAngle: a + .pi * 0.6, clockwise: false)
            ctx.stroke(arc, gray(1, 0.7), width: 1.6 * k)
        }
        ctx.restoreGState()
    }

    private static func drawCenterText(_ text: String, color: CGColor, center: CGPoint, maxWidth: CGFloat, k: CGFloat) {
        var size = 15 * k
        var attributed: NSAttributedString
        repeat {
            let font = NSFont.systemFont(ofSize: size, weight: .heavy)
            let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
            attributed = NSAttributedString(string: text, attributes: [
                .font: rounded,
                .foregroundColor: NSColor(cgColor: mix(color, with: 1, 0.25)) ?? .white,
            ])
            size -= 0.5
        } while attributed.size().width > maxWidth && size > 6
        let s = attributed.size()
        attributed.draw(at: CGPoint(x: center.x - s.width / 2, y: center.y - s.height / 2))
    }

    // MARK: - 小工具

    private static func sector(_ c: CGPoint, _ rIn: CGFloat, _ rOut: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: c, radius: rOut, startAngle: start, endAngle: end, clockwise: false)
        p.addArc(center: c, radius: rIn, startAngle: end, endAngle: start, clockwise: true)
        p.closeSubpath()
        return p
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
    }

    private static func line(_ a: CGPoint, _ b: CGPoint) -> CGPath {
        let p = CGMutablePath()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: w, green: w, blue: w, alpha: a)
    }

    /// 把颜色往灰度 w 方向混合 k
    private static func mix(_ color: CGColor, with w: CGFloat, _ k: CGFloat) -> CGColor {
        guard let srgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let comps = srgb.components, comps.count >= 3 else { return color }
        return rgb(comps[0] + (w - comps[0]) * k, comps[1] + (w - comps[1]) * k, comps[2] + (w - comps[2]) * k)
    }
}

private extension CGContext {
    func fill(_ path: CGPath, _ color: CGColor) {
        addPath(path)
        setFillColor(color)
        fillPath()
    }

    func stroke(_ path: CGPath, _ color: CGColor, width: CGFloat, dash: [CGFloat] = [], cap: CGLineCap = .round) {
        saveGState()
        addPath(path)
        setStrokeColor(color)
        setLineWidth(width)
        setLineCap(cap)
        setLineDash(phase: 0, lengths: dash)
        strokePath()
        restoreGState()
    }

    func fillRadial(_ path: CGPath, colors: [CGColor], center: CGPoint, radius: CGFloat) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)
        else { return }
        saveGState()
        addPath(path)
        clip()
        drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                           options: [.drawsAfterEndLocation])
        restoreGState()
    }
}
