import AppKit
import QuartzCore
import SwiftUI

/// 鼠标停在组件的哪里：某一段，或者圆心
enum HoverTarget: Equatable {
    case segment(ProviderID)
    case center
}

/// 桌面组件的共享状态：圆心位置（算悬停位置）、悬停目标、最近一次被点的时间（轻微回弹）
@MainActor
final class PetState {
    var center: CGPoint = .zero
    var hovered: HoverTarget?
    var pokeTime: Date = .distantPast

    func poke() { pokeTime = Date() }
}

/// 五段刻度环的几何：按组件边长等比缩放，悬停判断和绘制共用
enum RingGeometry {
    static let outer: CGFloat = 0.43
    static let inner: CGFloat = 0.26
    static let gapDegrees: CGFloat = 3.5

    /// 屏幕坐标（y 向上）下，点落在哪一段或圆心；环外返回 nil
    static func target(at point: CGPoint, center: CGPoint, size: CGFloat) -> HoverTarget? {
        let dx = point.x - center.x, dy = point.y - center.y
        let r = hypot(dx, dy)
        if r < size * inner - 2 { return .center }
        guard r <= size * outer + 5 else { return nil }
        var angle = atan2(dx, dy)  // 0 在 12 点方向，顺时针增大
        if angle < 0 { angle += 2 * .pi }
        let all = ProviderID.allCases
        let index = min(all.count - 1, Int(angle / (2 * .pi / CGFloat(all.count))))
        return .segment(all[index])
    }
}

/// 某一时刻组件「应该」是什么样（目标值）；PetView 负责把画面缓动过去
struct PetParams {
    /// 每家一段，从 12 点起顺时针；fill 为剩余比例，nil 表示没有数据
    var segments: [(provider: ProviderID, fill: Double?)]
    var hovered: HoverTarget?
    /// 悬停某段时圆心显示的读数
    var centerText: (text: String, color: CGColor)?
    var refreshing: Bool
    var sincePoke: Double
    /// 桌面上的本体带投影；面板头像不带
    var onDesktop: Bool

    @MainActor
    static func make(store: QuotaStore, pet: PetState, onDesktop: Bool) -> PetParams {
        let hovered = onDesktop ? pet.hovered : nil
        var center: (String, CGColor)?
        if case .segment(let p) = hovered {
            center = (store.snapshots[p]?.shortValue ?? "--", p.cgColor)
        }
        return PetParams(
            segments: ProviderID.allCases.map { ($0, store.snapshots[$0]?.ringFill) },
            hovered: hovered,
            centerText: center,
            refreshing: store.refreshing,
            sincePoke: Date().timeIntervalSince(pet.pokeTime),
            onDesktop: onDesktop)
    }
}

/// 实际画到屏幕上的一帧：数值都是缓动后的
struct RingFrame {
    var providers: [ProviderID] = []
    var fills: [CGFloat?] = []
    /// 每段外扩程度 0...1
    var lift: [CGFloat] = []
    /// 非悬停段变暗程度 0...1
    var dim: CGFloat = 0
    /// 悬停圆心的高亮 0...1
    var centerGlow: CGFloat = 0
    var text: (String, CGColor)?
    /// 圆心读数出现程度 0...1
    var textAppear: CGFloat = 0
    var refreshing = false
    var spin: CGFloat = 0
    var bounce: CGFloat = 1
    var onDesktop = true

    /// 按时间常数 tau（秒）把 x 平滑地趋近 target，与帧率无关；返回是否还在动
    private static func approach(_ x: inout CGFloat, _ target: CGFloat, _ dt: Double, _ tau: Double) -> Bool {
        x += (target - x) * CGFloat(1 - exp(-dt / tau))
        if abs(target - x) < 0.002 { x = target; return false }
        return true
    }

    /// 向目标走一步，返回是否还有动画在进行
    mutating func step(toward p: PetParams, dt: Double) -> Bool {
        var moving = false
        let n = p.segments.count
        if fills.count != n {
            providers = p.segments.map(\.provider)
            fills = Array(repeating: nil, count: n)
            lift = Array(repeating: 0, count: n)
        }
        onDesktop = p.onDesktop
        for i in 0..<n {
            providers[i] = p.segments[i].provider
            if let target = p.segments[i].fill {
                // 第一次拿到数据时从 0 扫到当前值
                var f = fills[i] ?? 0
                moving = Self.approach(&f, CGFloat(target), dt, 0.22) || moving
                fills[i] = f
            } else {
                fills[i] = nil
            }
            let targetLift: CGFloat
            switch p.hovered {
            case .segment(let h) where ProviderID.allCases.firstIndex(of: h) == i: targetLift = 1
            case .center: targetLift = 0.5
            default: targetLift = 0
            }
            moving = Self.approach(&lift[i], targetLift, dt, 0.07) || moving
        }
        var isSegment = false
        if case .segment = p.hovered { isSegment = true }
        moving = Self.approach(&dim, isSegment ? 1 : 0, dt, 0.08) || moving
        moving = Self.approach(&centerGlow, p.hovered == .center ? 1 : 0, dt, 0.08) || moving

        // 圆心读数：换了内容就从小淡入，没有内容就淡出
        if let t = p.centerText {
            if text?.0 != t.text {
                text = (t.text, t.color)
                textAppear = 0
            }
            moving = Self.approach(&textAppear, 1, dt, 0.07) || moving
        } else if text != nil {
            moving = Self.approach(&textAppear, 0, dt, 0.06) || moving
            if textAppear == 0 { text = nil }
        }

        refreshing = p.refreshing
        if refreshing {
            spin += CGFloat(dt * 5)
            moving = true
        }
        bounce = p.sincePoke < 0.8 ? 1 + CGFloat(sin(p.sincePoke * 14) * exp(-p.sincePoke * 5)) * 0.06 : 1
        return moving || p.sincePoke < 0.8
    }
}

/// 用 CoreGraphics 画组件，display link 驱动：有动画时 60 帧，静止时只低频检查有没有变化；
/// 窗口被遮挡或隐藏时不画。
@MainActor
final class PetView: NSView {
    private let params: () -> PetParams
    private var link: CADisplayLink?
    private var frameState = RingFrame()
    private var lastTick: CFTimeInterval = 0
    private var animating = true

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
        l.preferredFrameRateRange = Self.activeRate
        l.add(to: .main, forMode: .common)
        link = l
    }

    private static let idleRate = CAFrameRateRange(minimum: 8, maximum: 10, preferred: 10)
    private static let activeRate = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)

    /// 悬停或点击变化时立刻切到高帧率，不等下一次低频检查
    func wake() {
        animating = true
        link?.preferredFrameRateRange = Self.activeRate
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        let dt = lastTick == 0 ? 1.0 / 60 : min(0.1, now - lastTick)
        lastTick = now
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { return }
        let before = animating
        animating = frameState.step(toward: params(), dt: dt)
        if animating || before { needsDisplay = true }
        link?.preferredFrameRateRange = animating ? Self.activeRate : Self.idleRate
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PetRenderer.draw(ctx, size: bounds.size, frameState)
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
    static func draw(_ ctx: CGContext, size: CGSize, _ f: RingFrame) {
        let S = min(size.width, size.height)
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let k = S / 92

        if f.onDesktop {
            let shadow = CGRect(x: c.x - S * 0.36, y: c.y + S * 0.40, width: S * 0.72, height: S * 0.08)
            ctx.fillRadial(CGPath(ellipseIn: shadow, transform: nil), colors: [gray(0, 0.3), gray(0, 0)],
                           center: CGPoint(x: shadow.midX, y: shadow.midY), radius: S * 0.36)
        }

        ctx.saveGState()
        // 点击或刷新完成时轻轻弹一下
        ctx.translateBy(x: c.x, y: c.y)
        ctx.scaleBy(x: f.bounce, y: f.bounce)
        ctx.translateBy(x: -c.x, y: -c.y)

        // 底盘
        let bezelR = f.onDesktop ? S * 0.47 : S * 0.5
        ctx.fill(circle(c, bezelR), rgb(0.13, 0.15, 0.17))
        ctx.stroke(circle(c, bezelR - 0.6 * k), gray(1, 0.22), width: 1.2 * k)

        let rOut = S * RingGeometry.outer, rIn = S * RingGeometry.inner
        let n = f.fills.count
        let span = 2 * CGFloat.pi / CGFloat(max(n, 1))
        let gap = RingGeometry.gapDegrees * .pi / 180

        for i in 0..<n {
            let start = -CGFloat.pi / 2 + CGFloat(i) * span + gap / 2
            let end = start + span - gap
            let outer = rOut + 3 * k * f.lift[i]
            let alpha = 1 - 0.65 * f.dim * (1 - f.lift[i])
            let full = sector(c, rIn, outer, start, end)
            let provider = f.providers[i]
            let color = provider.cgColor
            // 渐变沿着这一段的弧从起点铺到终点
            let rm = (rIn + outer) / 2
            let from = CGPoint(x: c.x + rm * cos(start), y: c.y + rm * sin(start))
            let to = CGPoint(x: c.x + rm * cos(end), y: c.y + rm * sin(end))

            guard let fill = f.fills[i] else {
                ctx.fill(full, gray(0.5, 0.25 * alpha))
                ctx.stroke(full, gray(0.6, 0.6 * alpha), width: 1 * k, dash: [2 * k, 2 * k], cap: .butt)
                continue
            }
            ctx.fillLinear(full, stops: provider.palette, from: from, to: to, alpha: 0.22 * alpha)
            if fill > 0.001 {
                ctx.fillLinear(sector(c, rIn, outer, start, start + (end - start) * min(1, fill)),
                               stops: provider.palette, from: from, to: to, alpha: alpha)
            }
            // 25/50/75% 刻度
            for q in 1...3 {
                let a = start + (end - start) * CGFloat(q) / 4
                ctx.stroke(line(CGPoint(x: c.x + (outer - 5 * k) * cos(a), y: c.y + (outer - 5 * k) * sin(a)),
                                CGPoint(x: c.x + outer * cos(a), y: c.y + outer * sin(a))),
                           rgb(0.13, 0.15, 0.17, 0.85), width: 1.3 * k, cap: .butt)
            }
            if fill < 0.1 {
                ctx.stroke(full, color.copy(alpha: alpha)!, width: 1.4 * k)
                let mid = (start + end) / 2
                let dot = CGPoint(x: c.x + rm * cos(mid), y: c.y + rm * sin(mid))
                ctx.fill(circle(dot, 3.6 * k), gray(1, 0.9 * alpha))
                ctx.fill(circle(dot, 2.7 * k), rgb(0.95, 0.30, 0.30, alpha))
            }
        }

        // 圆心：悬停时提亮并描一圈细光
        let coreR = rIn - 3 * k
        let g = 0.06 * f.centerGlow
        ctx.fill(circle(c, coreR), rgb(0.10 + g, 0.11 + g, 0.13 + g))
        if f.centerGlow > 0.01 {
            ctx.stroke(circle(c, coreR - 0.8 * k), gray(1, 0.28 * f.centerGlow), width: 1.2 * k)
            // 五个彩色小点示意「全部」
            for j in 0..<5 {
                let angle = -CGFloat.pi / 2 + CGFloat(j) * 2 * .pi / 5
                let d = CGPoint(x: c.x + coreR * 0.42 * cos(angle), y: c.y + coreR * 0.42 * sin(angle))
                // 圆心读数出现时让位，避免和数字叠在一起
                let a = f.centerGlow * (1 - f.textAppear)
                ctx.fill(circle(d, 1.9 * k * a), f.providers[j].cgColor.copy(alpha: a)!)
            }
        }
        if let text = f.text, f.textAppear > 0.01 {
            drawCenterText(text.0, color: text.1, center: c, maxWidth: (rIn - 4 * k) * 2, k: k,
                           alpha: f.textAppear, scale: 0.8 + 0.2 * f.textAppear)
        } else if f.refreshing {
            let arc = CGMutablePath()
            arc.addArc(center: c, radius: rIn * 0.45, startAngle: f.spin, endAngle: f.spin + .pi * 0.6, clockwise: false)
            ctx.stroke(arc, gray(1, 0.7), width: 1.6 * k)
        }
        ctx.restoreGState()
    }

    private static func drawCenterText(_ text: String, color: CGColor, center: CGPoint, maxWidth: CGFloat, k: CGFloat,
                                       alpha: CGFloat, scale: CGFloat) {
        var size = 15 * k
        var attributed: NSAttributedString
        repeat {
            let font = NSFont.systemFont(ofSize: size, weight: .heavy)
            let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
            attributed = NSAttributedString(string: text, attributes: [
                .font: rounded,
                .foregroundColor: (NSColor(cgColor: mix(color, with: 1, 0.25)) ?? .white).withAlphaComponent(alpha),
            ])
            size -= 0.5
        } while attributed.size().width > maxWidth && size > 6
        let s = attributed.size()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: scale, y: scale)
        attributed.draw(at: CGPoint(x: -s.width / 2, y: -s.height / 2))
        ctx.restoreGState()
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

    /// 用多段颜色的线性渐变填充 path，整体乘上 alpha
    func fillLinear(_ path: CGPath, stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint, alpha: CGFloat) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray,
                                 locations: stops.map(\.0)) else { return }
        saveGState()
        setAlpha(alpha)
        addPath(path)
        clip()
        drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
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
