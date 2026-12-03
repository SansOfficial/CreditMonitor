import AppKit
import SwiftUI

/// 不抢焦点、常驻所有桌面空间的透明浮窗
final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 悬浮球的容器：自己处理拖动、单击、右键，鼠标事件不交给 SwiftUI
final class BallContainerView: NSView {
    var onClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var onDragEnd: (() -> Void)?
    var onDragMove: (() -> Void)?

    private var downPoint: NSPoint = .zero
    private var startOrigin: NSPoint = .zero
    private var dragging = false

    init<Content: View>(frame: NSRect, root: Content) {
        super.init(frame: frame)
        let host = NSHostingView(rootView: root)
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 只有圆球范围内响应鼠标，四角透明区域点穿
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let r = BallView.diameter / 2
        return hypot(local.x - bounds.midX, local.y - bounds.midY) <= r ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downPoint = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        let dx = p.x - downPoint.x, dy = p.y - downPoint.y
        if !dragging, hypot(dx, dy) < 3 { return }
        dragging = true
        window?.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
        onDragMove?()
    }

    override func mouseUp(with event: NSEvent) {
        if dragging { onDragEnd?() } else { onClick?() }
        dragging = false
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }
}
