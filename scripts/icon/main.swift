import AppKit

// 生成 App 图标：深色圆角方形底 + 四段刻度环（与桌面组件同一套绘制代码）
// 用法：由 scripts/make-icon.sh 调用，参数是输出目录（.iconset）

MainActor.assumeIsolated {
    let out = CommandLine.arguments[1]

    func render(_ px: Int) -> Data {
        let S = CGFloat(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let gc = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = gc
        let ctx = gc.cgContext
        // 翻转成 y 向下，和组件绘制一致
        ctx.translateBy(x: 0, y: S)
        ctx.scaleBy(x: 1, y: -1)

        // macOS 图标栅格：1024 画布里主体 824，圆角约 185
        let u = S / 1024
        let body = CGRect(x: 100 * u, y: 92 * u, width: 824 * u, height: 824 * u)
        let shape = CGPath(roundedRect: body, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 10 * u), blur: 24 * u,
                      color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.addPath(shape)
        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.10, blue: 0.16, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        // 底色：上亮下暗的深蓝渐变，左上角一点紫色光
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let bg = CGGradient(colorsSpace: space, colors: [
            CGColor(srgbRed: 0.15, green: 0.18, blue: 0.29, alpha: 1),
            CGColor(srgbRed: 0.05, green: 0.06, blue: 0.11, alpha: 1),
        ] as CFArray, locations: nil)!
        ctx.drawLinearGradient(bg, start: CGPoint(x: body.midX, y: body.minY), end: CGPoint(x: body.midX, y: body.maxY), options: [])
        let glow = CGGradient(colorsSpace: space, colors: [
            CGColor(srgbRed: 0.55, green: 0.40, blue: 0.95, alpha: 0.28),
            CGColor(srgbRed: 0.55, green: 0.40, blue: 0.95, alpha: 0),
        ] as CFArray, locations: nil)!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: body.minX + 160 * u, y: body.minY + 120 * u), startRadius: 0,
                               endCenter: CGPoint(x: body.minX + 160 * u, y: body.minY + 120 * u), endRadius: 520 * u, options: [])
        ctx.restoreGState()
        ctx.addPath(shape)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10))
        ctx.setLineWidth(3 * u)
        ctx.strokePath()

        // 刻度环：各家填到不同高度，圆心亮起各家的彩点
        var f = RingFrame()
        let fills: [ProviderID: Double] = [.claude: 0.72, .codex: 0.5, .antigravity: 0.88, .deepseek: 1]
        let params = PetParams(segments: ProviderID.allCases.map { ($0, fills[$0]) }, hovered: .center, centerText: nil,
                               refreshing: false, sincePoke: 10, onDesktop: false)
        for _ in 0..<400 { _ = f.step(toward: params, dt: 1.0 / 60) }
        let ring = 640 * u
        ctx.saveGState()
        ctx.translateBy(x: body.midX - ring / 2, y: body.midY - ring / 2)
        PetRenderer.draw(ctx, size: CGSize(width: ring, height: ring), f)
        ctx.restoreGState()

        NSGraphicsContext.current = nil
        return rep.representation(using: .png, properties: [:])!
    }

    // iconutil 需要的文件名和像素尺寸
    for base in [16, 32, 128, 256, 512] {
        try! render(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
        try! render(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
    }
}
