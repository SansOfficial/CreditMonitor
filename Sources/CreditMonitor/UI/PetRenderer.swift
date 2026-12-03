import AppKit
import QuartzCore
import SwiftUI

/// 桌宠的共享状态：球心位置（给眼睛追鼠标用）和最近一次被戳的时间（果冻回弹）
@MainActor
final class PetState {
    var center: CGPoint = .zero
    var pokeTime: Date = .distantPast

    func poke() { pokeTime = Date() }
}

struct PetParams {
    /// 球里的能量柱：从左到右每家一根，高度 = 该家剩余比例，nil 表示没有数据
    var columns: [(color: CGColor, fill: Double?)]
    var mood: Mood
    var refreshing: Bool
    /// 眼睛朝向，-1...1（画布坐标，y 向下）
    var look: CGVector
    var time: Double
    /// 距离上次被戳的秒数
    var sincePoke: Double
    /// 桌面上的本体带投影；面板头像不带，球也画得更满
    var onDesktop: Bool

    @MainActor
    static func make(store: QuotaStore, pet: PetState, onDesktop: Bool) -> PetParams {
        let now = Date()
        var look = CGVector.zero
        if onDesktop {
            let m = NSEvent.mouseLocation
            let dx = m.x - pet.center.x, dy = pet.center.y - m.y
            let d = max(1, hypot(dx, dy))
            let k = min(1, d / 140)
            look = CGVector(dx: dx / d * k, dy: dy / d * k)
        }
        return PetParams(
            columns: ProviderID.allCases.map { ($0.cgColor, store.snapshots[$0]?.ringFill) },
            mood: store.mood,
            refreshing: store.refreshing,
            look: look,
            time: now.timeIntervalSinceReferenceDate,
            sincePoke: now.timeIntervalSince(pet.pokeTime),
            onDesktop: onDesktop)
    }
}

/// 用 CoreGraphics 画桌宠，display link 驱动；窗口被遮挡或隐藏时不重绘。
/// 不用 SwiftUI Canvas：TimelineView 每帧重排整棵视图，常驻时 CPU 占用高出几倍。
@MainActor
final class PetView: NSView {
    private let params: () -> PetParams
    private var link: CADisplayLink?
    private var lastDraw = Date.distantPast
    /// 闲着时的帧率；鼠标靠近、刚被戳、正在刷新时用 24 帧
    private let idleFPS: Double = 10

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
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 24, preferred: 24)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { return }
        let now = Date()
        if now.timeIntervalSince(lastDraw) < 1 / idleFPS - 0.005, !isActive(in: window) { return }
        lastDraw = now
        needsDisplay = true
    }

    private func isActive(in window: NSWindow) -> Bool {
        let p = params()
        if p.refreshing || p.sincePoke < 1.5 { return true }
        let m = NSEvent.mouseLocation, f = window.frame
        return hypot(m.x - f.midX, m.y - f.midY) < 220
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PetRenderer.draw(ctx, size: bounds.size, params())
    }
}

/// 在 SwiftUI 里嵌一只桌宠（详情面板头像）
struct PetAvatar: NSViewRepresentable {
    let store: QuotaStore
    let pet: PetState

    func makeNSView(context: Context) -> PetView {
        PetView { [store, pet] in PetParams.make(store: store, pet: pet, onDesktop: false) }
    }

    func updateNSView(_ nsView: PetView, context: Context) {}
}

/// 果冻能量球：玻璃球里五根会晃动的能量柱，从左到右是 Claude、Codex、Gemini、Antigravity、DeepSeek，
/// 每根的高度就是那家的剩余额度；表情跟着最紧张那家变
enum PetRenderer {
    static func draw(_ ctx: CGContext, size: CGSize, _ p: PetParams) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let R = p.onDesktop ? size.width * 0.40 : size.width * 0.46
        let t = p.time

        if p.onDesktop {
            let shadow = CGRect(x: c.x - R * 0.8, y: c.y + R - 1, width: R * 1.6, height: 7)
            ctx.fillRadial(CGPath(ellipseIn: shadow, transform: nil), colors: [gray(0, 0.28), gray(0, 0)],
                           center: CGPoint(x: shadow.midX, y: shadow.midY), radius: R * 0.8)
        }

        // 果冻形变：被戳后压扁再回弹 + 平时轻微呼吸，以底部为支点
        ctx.saveGState()
        let squish = p.sincePoke < 1.4 ? sin(p.sincePoke * 16) * exp(-p.sincePoke * 3.6) * 0.16 : 0
        let breathe = 1 + 0.018 * sin(t * 2.1)
        ctx.translateBy(x: c.x, y: c.y + R)
        ctx.scaleBy(x: (1 + squish) * breathe, y: (1 - squish) * breathe)
        ctx.translateBy(x: -c.x, y: -(c.y + R))

        let body = circle(c, R)
        ctx.fillRadial(body, colors: [gray(1), rgb(0.86, 0.90, 0.97)],
                       center: CGPoint(x: c.x - R * 0.3, y: c.y - R * 0.4), radius: R * 1.6)

        drawLiquid(ctx, c: c, R: R, p)

        // 玻璃高光和描边
        ctx.fill(CGPath(ellipseIn: CGRect(x: c.x - R * 0.66, y: c.y - R * 0.80, width: R * 0.58, height: R * 0.30),
                        transform: nil), gray(1, 0.8))
        ctx.fill(circle(CGPoint(x: c.x + R * 0.52, y: c.y - R * 0.50), R * 0.07), gray(1, 0.85))
        ctx.stroke(body, gray(1, 0.95), width: 1.2)
        ctx.stroke(circle(c, R + 0.7), gray(0, 0.14), width: 0.7)

        drawFace(ctx, c: c, R: R, p)
        ctx.restoreGState()
    }

    // MARK: - 能量液

    private static func drawLiquid(_ ctx: CGContext, c: CGPoint, R: CGFloat, _ p: PetParams) {
        let t = p.time
        let n = CGFloat(p.columns.count)
        let w = 2 * R / n
        ctx.saveGState()
        ctx.addPath(circle(c, R - 1.4))
        ctx.clip()

        for (i, col) in p.columns.enumerated() {
            let x0 = c.x - R + CGFloat(i) * w, x1 = x0 + w
            guard let fill = col.fill else {
                // 没数据：灰色斜纹
                ctx.saveGState()
                ctx.clip(to: CGRect(x: x0, y: c.y - R, width: w, height: 2 * R))
                var y = c.y - R
                while y < c.y + R + w {
                    ctx.stroke(line(CGPoint(x: x0, y: y), CGPoint(x: x1, y: y - w)), gray(0.6, 0.35), width: 1, cap: .butt)
                    y += 4
                }
                ctx.restoreGState()
                continue
            }
            let shown = fill <= 0 ? 0 : max(0.05, min(0.97, fill))
            let top = c.y + R - 2 * R * CGFloat(shown)
            let phase = t * 2.6 + Double(i) * 1.3
            let amp = fill >= 0.97 || fill <= 0 ? 0 : R * 0.035
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x0, y: c.y + R))
            var x = x0
            while x <= x1 + 0.5 {
                path.addLine(to: CGPoint(x: x, y: top + amp * CGFloat(sin(Double((x - c.x) / R) * 3 + phase))))
                x += 1.5
            }
            path.addLine(to: CGPoint(x: x1, y: c.y + R))
            path.closeSubpath()
            let light = mix(col.color, with: 1, 0.35)
            ctx.fillLinear(path, colors: [light, col.color], from: CGPoint(x: x0, y: top), to: CGPoint(x: x0, y: c.y + R))

            // 快见底的那根，底部闪红光
            if fill < 0.1 {
                let pulse = CGFloat(0.5 + 0.5 * sin(t * 5))
                ctx.fillLinear(CGPath(rect: CGRect(x: x0, y: c.y + R * 0.55, width: w, height: R * 0.45), transform: nil),
                               colors: [rgb(1, 0.2, 0.2, 0), rgb(1, 0.2, 0.2, 0.25 + 0.35 * pulse)],
                               from: CGPoint(x: x0, y: c.y + R * 0.55), to: CGPoint(x: x0, y: c.y + R))
            }
            // 柱子里慢慢上浮的小气泡
            let prog = (t * 0.25 + Double(i) * 0.21).truncatingRemainder(dividingBy: 1)
            let by = c.y + R - CGFloat(prog) * (c.y + R - top)
            if by > top + 3 {
                ctx.stroke(circle(CGPoint(x: x0 + w / 2 + w * 0.2 * CGFloat(sin(t + Double(i))), y: by), R * 0.04 + 0.5),
                           gray(1, 0.7), width: 0.6)
            }
        }
        // 柱子之间的玻璃隔板
        for i in 1..<p.columns.count {
            let x = c.x - R + CGFloat(i) * w
            ctx.stroke(line(CGPoint(x: x, y: c.y - R), CGPoint(x: x, y: c.y + R)), gray(1, 0.85), width: 1, cap: .butt)
        }
        ctx.restoreGState()
    }

    // MARK: - 表情

    private static func drawFace(_ ctx: CGContext, c: CGPoint, R: CGFloat, _ p: PetParams) {
        let t = p.time
        let ink = rgb(0.15, 0.17, 0.24)
        let eyeDX = R * 0.33, eyeY = c.y - R * 0.10
        let eyeW = R * 0.18, eyeH = R * 0.26
        let blink: CGFloat = t.truncatingRemainder(dividingBy: 4.3) < 0.13 ? 0.12 : 1
        // 刷新时眼珠滴溜溜转，像在思考
        let look = p.refreshing ? CGVector(dx: cos(t * 5) * 0.8, dy: -0.6 + sin(t * 5) * 0.3) : p.look

        for s: CGFloat in [-1, 1] {
            let ec = CGPoint(x: c.x + s * eyeDX, y: eyeY)
            if p.mood == .unknown {
                ctx.stroke(line(CGPoint(x: ec.x - eyeW * 0.7, y: ec.y), CGPoint(x: ec.x + eyeW * 0.7, y: ec.y)),
                           ink, width: R * 0.06)
                continue
            }
            let pc = CGPoint(x: ec.x + look.dx * eyeW * 0.4, y: ec.y + look.dy * eyeH * 0.25)
            let h = eyeH * blink
            // 白眼眶垫底，眼睛压在任何颜色的能量柱上都看得清
            ctx.fill(CGPath(ellipseIn: CGRect(x: ec.x - eyeW * 0.95, y: ec.y - eyeH * blink * 0.8 - 1,
                                              width: eyeW * 1.9, height: eyeH * blink * 1.6 + 2), transform: nil),
                     gray(1, 0.92))
            ctx.fill(CGPath(ellipseIn: CGRect(x: pc.x - eyeW / 2, y: pc.y - h / 2, width: eyeW, height: h), transform: nil), ink)
            if blink > 0.5 {
                ctx.fill(circle(CGPoint(x: pc.x - eyeW * 0.15, y: pc.y - h * 0.2), eyeW * 0.22), gray(1))
            }
            if p.mood == .sad {
                // 八字眉：靠里的一端更高
                ctx.stroke(line(CGPoint(x: ec.x + s * eyeW * 0.8, y: eyeY - eyeH * 0.85),
                                CGPoint(x: ec.x - s * eyeW * 0.6, y: eyeY - eyeH * 1.25)), ink, width: R * 0.05)
            }
        }

        if p.mood == .happy {
            for s: CGFloat in [-1, 1] {
                ctx.fill(CGPath(ellipseIn: CGRect(x: c.x + s * R * 0.55 - R * 0.12, y: eyeY + R * 0.17,
                                                  width: R * 0.24, height: R * 0.12), transform: nil),
                         rgb(1, 0.5, 0.6, 0.45))
            }
        }

        let my = c.y + R * 0.22, mw = R * 0.17
        let mouth = CGMutablePath()
        switch p.mood {
        case .happy:
            mouth.move(to: CGPoint(x: c.x - mw, y: my))
            mouth.addQuadCurve(to: CGPoint(x: c.x + mw, y: my), control: CGPoint(x: c.x, y: my + R * 0.30))
            mouth.closeSubpath()
            ctx.stroke(mouth, gray(1, 0.9), width: R * 0.09)
            ctx.fill(mouth, ink)
        case .neutral:
            mouth.move(to: CGPoint(x: c.x - mw * 0.8, y: my))
            mouth.addQuadCurve(to: CGPoint(x: c.x + mw * 0.8, y: my), control: CGPoint(x: c.x, y: my + R * 0.08))
            ctx.stroke(mouth, gray(1, 0.9), width: R * 0.12)
            ctx.stroke(mouth, ink, width: R * 0.055)
        case .sad:
            mouth.move(to: CGPoint(x: c.x - mw * 0.8, y: my + R * 0.06))
            mouth.addQuadCurve(to: CGPoint(x: c.x + mw * 0.8, y: my + R * 0.06), control: CGPoint(x: c.x, y: my - R * 0.12))
            ctx.stroke(mouth, gray(1, 0.9), width: R * 0.12)
            ctx.stroke(mouth, ink, width: R * 0.055)
            // 汗珠上下晃
            let d = CGPoint(x: c.x + R * 0.62, y: c.y - R * 0.40 + R * 0.04 * CGFloat(sin(t * 3)))
            let drop = CGMutablePath()
            drop.move(to: CGPoint(x: d.x, y: d.y - R * 0.18))
            drop.addQuadCurve(to: CGPoint(x: d.x + R * 0.09, y: d.y), control: CGPoint(x: d.x + R * 0.08, y: d.y - R * 0.08))
            drop.addArc(center: d, radius: R * 0.09, startAngle: 0, endAngle: .pi, clockwise: false)
            drop.addQuadCurve(to: CGPoint(x: d.x, y: d.y - R * 0.18), control: CGPoint(x: d.x - R * 0.08, y: d.y - R * 0.08))
            ctx.fill(drop, rgb(0.55, 0.80, 1))
            ctx.stroke(drop, gray(1), width: 0.6)
        case .unknown:
            mouth.addEllipse(in: CGRect(x: c.x - R * 0.06, y: my - R * 0.02, width: R * 0.12, height: R * 0.10))
            ctx.stroke(mouth, ink, width: R * 0.045)
            // 没数据时打瞌睡，飘出 z
            let prog = CGFloat((t * 0.5).truncatingRemainder(dividingBy: 1))
            let font = NSFont.systemFont(ofSize: R * 0.32, weight: .heavy)
            let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: R * 0.32) } ?? font
            NSAttributedString(string: "z", attributes: [
                .font: rounded,
                .foregroundColor: NSColor(cgColor: ink)!.withAlphaComponent(1 - prog),
            ]).draw(at: CGPoint(x: c.x + R * 0.5 + R * 0.15 * prog, y: c.y - R * 0.7 - R * 0.35 * prog))
        }
    }

    // MARK: - 小工具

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

    func fillLinear(_ path: CGPath, colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)
        else { return }
        saveGState()
        addPath(path)
        clip()
        drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }
}
