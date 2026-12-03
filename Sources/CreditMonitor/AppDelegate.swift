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
    private var hovering = false
    private var hoverTimer: Timer?
    private var outsideClickMonitor: Any?
    private var subscriptions = Set<AnyCancellable>()

    private static let originKey = "ballOrigin"
    private static let ballSize = NSSize(width: BallMetrics.size, height: BallMetrics.size)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        ball = FloatingPanel(contentRect: NSRect(origin: initialOrigin(), size: Self.ballSize))
        let petView = PetView { [store, pet] in
            PetParams.make(store: store, pet: pet, onDesktop: true)
        }
        let container = BallContainerView(frame: NSRect(origin: .zero, size: Self.ballSize), content: petView)
        container.onClick = { [weak self] in
            self?.pet.poke()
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
        // 额度跌破或回满时桌宠主动说一句
        store.$announcement.compactMap { $0 }.sink { [weak self] a in
            self?.showBubble(a.text, for: 6)
        }.store(in: &subscriptions)
        // 刷新完成时弹一下
        store.$refreshing.removeDuplicates().dropFirst().filter { !$0 }.sink { [weak self] _ in
            self?.pet.poke()
        }.store(in: &subscriptions)
        store.start()

        // 非激活浮窗收不到稳定的 mouseEntered，改为定时看鼠标是否在球上
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkHover() }
        }
    }

    private func checkHover() {
        let m = NSEvent.mouseLocation
        let inside = hypot(m.x - pet.center.x, m.y - pet.center.y) <= BallMetrics.size / 2 - 2
        if inside != hovering {
            hovering = inside
            hover(inside)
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

    private func hover(_ inside: Bool) {
        hoverShow?.cancel()
        guard inside else {
            hideBubble()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.detail?.isVisible != true else { return }
            self.showBubble(self.store.speech, rows: self.hoverRows(), for: nil)
        }
        hoverShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    /// 悬停时列出每家的剩余，顺序和球里的能量柱一致
    private func hoverRows() -> [BubbleRow] {
        ProviderID.allCases.map { p in
            let s = store.snapshots[p]
            let value: String
            if let s, s.ringFill != nil {
                value = p == .deepseek ? (s.balance ?? "--") : "\(Int(((s.ringFill ?? 0) * 100).rounded()))%"
            } else {
                value = s?.error != nil ? "出错" : "--"
            }
            return BubbleRow(provider: p, value: value, low: (s?.ringFill ?? 1) < 0.15 || (s?.error != nil && s?.ringFill == nil))
        }
    }

    private func showBubble(_ text: String, rows: [BubbleRow] = [], for seconds: TimeInterval?) {
        guard detail?.isVisible != true else { return }
        let view = NSHostingView(rootView: BubbleView(text: text, rows: rows, tail: opensLeft ? .trailing : .leading))
        view.frame.size = view.fittingSize
        if bubble == nil { bubble = FloatingPanel(contentRect: .zero) }
        bubble?.contentView = view
        positionBubble()
        bubble?.orderFrontRegardless()
        bubbleHide?.cancel()
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.hideBubble() }
            bubbleHide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    private func hideBubble() {
        bubbleHide?.cancel()
        bubble?.orderOut(nil)
    }

    private func positionBubble() {
        guard let bubble, let view = bubble.contentView else { return }
        let size = view.fittingSize
        let b = ball.frame
        let x = opensLeft ? b.minX - size.width + 10 : b.maxX - 10
        bubble.setFrame(NSRect(x: x, y: b.midY - size.height / 2, width: size.width, height: size.height), display: true)
    }

    // MARK: 详情面板

    private func toggleDetail() {
        if detail?.isVisible == true { hideDetail() } else { showDetail() }
    }

    private func showDetail() {
        if detail == nil {
            let controller = NSHostingController(rootView: DetailView(store: store, pet: pet))
            controller.sizingOptions = .preferredContentSize
            let panel = FloatingPanel(contentRect: .zero)
            panel.contentViewController = controller
            detail = panel
        }
        positionDetail()
        detail?.orderFrontRegardless()
        store.refreshIfStale()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hideDetail() }
        }
    }

    private func hideDetail() {
        detail?.orderOut(nil)
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m) }
        outsideClickMonitor = nil
    }

    private func positionDetail() {
        guard let detail,
              let screen = ball.screen ?? NSScreen.main,
              let view = detail.contentViewController?.view
        else { return }
        let size = view.fittingSize
        let b = ball.frame, vf = screen.visibleFrame
        let x = opensLeft ? b.minX - size.width + 10 : b.maxX - 10
        let y = min(max(b.maxY - size.height, vf.minY), vf.maxY - size.height)
        detail.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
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
