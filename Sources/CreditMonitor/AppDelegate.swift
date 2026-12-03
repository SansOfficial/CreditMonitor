import AppKit
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = QuotaStore()
    private let pet = PetState()
    private var ball: FloatingPanel!
    private var detail: FloatingPanel?
    private var bubble: FloatingPanel?
    private var bubbleHide: DispatchWorkItem?
    private var hoverShow: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var petView: PetView!
    /// 气泡 / 详情面板是否处于「显示」状态（淡出动画期间窗口还在，但已算隐藏）
    private var bubbleShown = false
    private var detailShown = false
    private var bubbleGeneration = 0
    private var outsideClickMonitor: Any?
    private var subscriptions = Set<AnyCancellable>()

    private static let originKey = "ballOrigin"
    private static let ballSize = NSSize(width: BallMetrics.size, height: BallMetrics.size)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        ball = FloatingPanel(contentRect: NSRect(origin: initialOrigin(), size: Self.ballSize))
        petView = PetView { [store, pet] in
            PetParams.make(store: store, pet: pet, onDesktop: true)
        }
        let container = BallContainerView(frame: NSRect(origin: .zero, size: Self.ballSize), content: petView)
        container.onClick = { [weak self] in
            self?.pet.poke()
            self?.petView.wake()
            self?.hideBubble()
            self?.toggleDetail()
        }
        container.onRightClick = { [weak self] event in self?.showMenu(event, in: container) }
        container.onDragMove = { [weak self] in self?.ballMoved() }
        container.onDragEnd = { [weak self] in self?.saveOrigin() }
        ball.contentView = container
        ball.orderFrontRegardless()
        ballMoved()

        // 详情面板内容高度变化时重新贴到球旁边
        store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.positionDetail() }
        }.store(in: &subscriptions)
        // 额度跌破或回满时主动提醒一句
        store.$announcement.compactMap { $0 }.sink { [weak self] a in
            self?.showBubble(a.text, for: 6)
        }.store(in: &subscriptions)
        // 刷新完成时弹一下
        store.$refreshing.removeDuplicates().dropFirst().sink { [weak self] refreshing in
            if !refreshing { self?.pet.poke() }
            self?.petView.wake()
        }.store(in: &subscriptions)
        store.start()

        // 非激活浮窗收不到稳定的 mouseEntered，改为定时看鼠标停在哪一段
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHover() }
        }
    }

    private func checkHover() {
        let over = RingGeometry.target(at: NSEvent.mouseLocation, center: pet.center, size: BallMetrics.size)
        if over != pet.hovered {
            pet.hovered = over
            petView.wake()
            hover(over)
        }
    }

    // MARK: 位置

    private func initialOrigin() -> NSPoint {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let p = NSPointFromString(saved)
            let rect = NSRect(origin: p, size: Self.ballSize)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) { return p }
        }
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: vf.maxX - Self.ballSize.width - 24, y: vf.maxY - Self.ballSize.height - 80)
    }

    private func saveOrigin() {
        UserDefaults.standard.set(NSStringFromPoint(ball.frame.origin), forKey: Self.originKey)
    }

    private func ballMoved() {
        pet.center = CGPoint(x: ball.frame.midX, y: ball.frame.midY)
        positionDetail()
        positionBubble()
    }

    /// 球在屏幕右半边时，面板和气泡放在左边
    private var opensLeft: Bool {
        guard let vf = (ball.screen ?? NSScreen.main)?.visibleFrame else { return true }
        return ball.frame.midX > vf.midX
    }

    // MARK: 气泡

    /// 停在哪一段就只显示那一家，停在圆心显示全部；离开时收起
    private func hover(_ target: HoverTarget?) {
        hoverShow?.cancel()
        guard let target else {
            hideBubble()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.detailShown else { return }
            let tail: HorizontalEdge = self.opensLeft ? .trailing : .leading
            switch target {
            case .segment(let p):
                self.showBubble(ProviderBubble(provider: p, snapshot: self.store.snapshots[p], tail: tail), for: nil)
            case .center:
                self.showBubble(AllProvidersBubble(snapshots: self.store.snapshots, tail: tail), for: nil)
            }
        }
        hoverShow = work
        // 气泡已经开着时（在段之间移动）立刻切换，否则稍等一下避免鼠标划过就弹
        DispatchQueue.main.asyncAfter(deadline: .now() + (bubbleShown ? 0 : 0.1), execute: work)
    }

    private func showBubble(_ text: String, for seconds: TimeInterval?) {
        showBubble(BubbleView(text: text, tail: opensLeft ? .trailing : .leading), for: seconds)
    }

    private func showBubble<Content: View>(_ content: Content, for seconds: TimeInterval?) {
        guard !detailShown else { return }
        let view = NSHostingView(rootView: content)
        view.frame.size = view.fittingSize
        if bubble == nil { bubble = FloatingPanel(contentRect: .zero) }
        guard let bubble else { return }
        bubbleGeneration += 1
        let target = bubbleFrame(for: view.frame.size)
        let wasShown = bubbleShown && bubble.isVisible
        bubble.contentView = view
        bubbleShown = true
        if wasShown {
            // 在段之间切换：直接换内容，窗口尺寸平滑过渡
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bubble.animator().setFrame(target, display: true)
                bubble.animator().alphaValue = 1
            }
        } else {
            // 从球的方向滑出并淡入
            bubble.setFrame(target.offsetBy(dx: opensLeft ? 10 : -10, dy: 0), display: false)
            bubble.alphaValue = 0
            bubble.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                bubble.animator().setFrame(target, display: true)
                bubble.animator().alphaValue = 1
            }
        }
        bubbleHide?.cancel()
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.hideBubble() }
            bubbleHide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    private func hideBubble() {
        bubbleHide?.cancel()
        hoverShow?.cancel()
        guard bubbleShown, let bubble else { return }
        bubbleShown = false
        bubbleGeneration += 1
        let generation = bubbleGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            bubble.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.bubbleGeneration == generation else { return }
                bubble.orderOut(nil)
            }
        })
    }

    /// 气泡竖直方向对准组件中心，但不超出屏幕
    private func bubbleFrame(for size: NSSize) -> NSRect {
        let b = ball.frame
        let x = opensLeft ? b.minX - size.width + 10 : b.maxX - 10
        var y = b.midY - size.height / 2
        if let vf = (ball.screen ?? NSScreen.main)?.visibleFrame {
            y = min(max(y, vf.minY), vf.maxY - size.height)
        }
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func positionBubble() {
        guard let bubble, bubbleShown, let view = bubble.contentView else { return }
        bubble.setFrame(bubbleFrame(for: view.fittingSize), display: true)
    }

    // MARK: 详情面板

    private func toggleDetail() {
        if detailShown { hideDetail() } else { showDetail() }
    }

    private func showDetail() {
        if detail == nil {
            let controller = NSHostingController(rootView: DetailView(store: store, pet: pet))
            controller.sizingOptions = .preferredContentSize
            let panel = FloatingPanel(contentRect: .zero)
            panel.contentViewController = controller
            detail = panel
        }
        guard let detail else { return }
        detailShown = true
        let target = detailFrame() ?? detail.frame
        // 从球的方向滑出并淡入
        detail.setFrame(target.offsetBy(dx: opensLeft ? 14 : -14, dy: 0), display: false)
        detail.alphaValue = 0
        detail.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            detail.animator().setFrame(target, display: true)
            detail.animator().alphaValue = 1
        }
        store.refreshIfStale()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hideDetail() }
        }
    }

    private func hideDetail() {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m) }
        outsideClickMonitor = nil
        guard detailShown, let detail else { return }
        detailShown = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            detail.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.detailShown else { return }
                detail.orderOut(nil)
            }
        })
    }

    private func detailFrame() -> NSRect? {
        guard let detail, let screen = ball.screen ?? NSScreen.main,
              let view = detail.contentViewController?.view else { return nil }
        let size = view.fittingSize
        let b = ball.frame, vf = screen.visibleFrame
        let x = opensLeft ? b.minX - size.width + 10 : b.maxX - 10
        let y = min(max(b.maxY - size.height, vf.minY), vf.maxY - size.height)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func positionDetail() {
        guard detailShown, let detail, let frame = detailFrame() else { return }
        detail.setFrame(frame, display: true)
    }

    // MARK: 右键菜单

    private func showMenu(_ event: NSEvent, in view: NSView) {
        hideDetail()
        hideBubble()
        let menu = NSMenu()
        menu.addItem(item("立即刷新", #selector(refresh)))
        menu.addItem(item("设置 DeepSeek API Key…", #selector(setDeepSeekKey)))
        menu.addItem(.separator())
        let login = item("开机自动启动", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("退出", #selector(quit)))
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func refresh() { store.refreshNow() }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func setDeepSeekKey() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "设置 DeepSeek API Key"
        alert.informativeText = "在 platform.deepseek.com → API keys 创建。保存在本机钥匙串；留空保存会删除已存的 key。"
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "sk-..."
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            Keychain.delete(service: DeepSeekProvider.keychainService, account: DeepSeekProvider.keychainAccount)
        } else {
            Keychain.save(service: DeepSeekProvider.keychainService, account: DeepSeekProvider.keychainAccount, value: key)
        }
        store.refreshNow()
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "开机自动启动设置失败"
            alert.informativeText = "\(error.localizedDescription)\n请把 App 放在“应用程序”文件夹后再试，或到 系统设置 → 通用 → 登录项 手动添加。"
            alert.runModal()
        }
    }
}
