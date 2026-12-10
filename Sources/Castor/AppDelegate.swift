import AppKit
import CastorCore
import QuartzCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = WorkspaceStore()
    let hotkeyManager = GlobalHotkeyManager()

    private var mainWindow: NSWindow!
    private var settingsWindow: NSWindow?
    private var orbPanel: OrbPanel?
    private var orbView: OrbInteractiveView?
    private var quickTaskPanel: QuickTaskPanel?

    private var isCollapsedToOrb = false
    private var isAnimatingTransition = false
    private var collapseTimerTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppearance(store.data.settings.appearanceMode)
        NSApp.setActivationPolicy(store.data.settings.hideDockIcon ? .accessory : .regular)
        setupMainMenu()
        setupMainWindow()
        setupOrbPanel()
        setupCallbacks()

        store.startMonitoring()
        refreshHotkeys()

        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        expandFromOrb()
        return true
    }

    func applicationDidResignActive(_ notification: Notification) {
        scheduleAutoCollapseIfNeeded()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        cancelAutoCollapse()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelAutoCollapse()
        orbView?.cancelHoverExpand()
        quickTaskPanel?.orderOut(nil)
        orbPanel?.orderOut(nil)
        store.stopMonitoring()
        hotkeyManager.teardown()
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            collapseToOrb()
            return false
        }
        return true
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === mainWindow {
            cancelAutoCollapse()
            store.syncWithDatabaseNow()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === quickTaskPanel {
            hideQuickTaskPanel()
        } else if window === mainWindow {
            scheduleAutoCollapseIfNeeded()
        }
    }

    // MARK: - Window & Orb Setup

    private func setupMainWindow() {
        let rootView = MainSidebarView(
            store: store,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onCollapseToOrb: { [weak self] in self?.collapseToOrb() },
            onRecordingStateChanged: { [weak self] recording in
                if recording {
                    self?.hotkeyManager.suspendAll()
                } else {
                    let failed = self?.hotkeyManager.resumeAll() ?? []
                    self?.store.setFailedHotkeys(failed)
                }
            }
        )

        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 480, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Castor"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.backgroundColor = CastorTheme.canvasNSColor
        window.contentViewController = hostingController
        window.contentView?.wantsLayer = true
        window.minSize = NSSize(width: 410, height: 400)
        window.maxSize = NSSize(width: 740, height: 1600)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("CastorMainWindowV3")
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.level = store.data.settings.alwaysOnTop ? .floating : .normal
        window.delegate = self

        self.mainWindow = window
    }

    private func setupOrbPanel() {
        let panel = OrbPanel()
        let view = OrbInteractiveView(frame: NSRect(x: 0, y: 0, width: OrbPanel.panelSize, height: OrbPanel.panelSize))
        view.onHoverTrigger = { [weak self] in
            guard let self else { return }
            self.handleOrbTrigger(self.store.data.settings.orbHoverAction, isHover: true)
        }
        view.onClickTrigger = { [weak self] in
            guard let self else { return }
            self.handleOrbTrigger(self.store.data.settings.orbClickAction, isHover: false)
        }
        view.onOpenMainWindow = { [weak self] in
            self?.expandFromOrb()
        }
        view.onOpenQuickTask = { [weak self] in
            self?.showQuickTaskPanel()
        }
        view.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        view.onQuit = {
            NSApp.terminate(nil)
        }

        panel.contentView = view
        self.orbPanel = panel
        self.orbView = view
        syncOrbConfiguration()
    }

    private func setupCallbacks() {
        store.onAlwaysOnTopChanged = { [weak self] alwaysOnTop in
            guard let self else { return }
            self.mainWindow.level = alwaysOnTop ? .floating : .normal
            if alwaysOnTop {
                self.cancelAutoCollapse()
            } else if !NSApp.isActive {
                self.scheduleAutoCollapseIfNeeded()
            }
        }
        store.onHotkeysChanged = { [weak self] in
            self?.refreshHotkeys()
        }
        store.onAutoCollapseSettingsChanged = { [weak self] in
            guard let self else { return }
            if !self.store.data.settings.autoCollapseEnabled {
                self.cancelAutoCollapse()
            } else if !NSApp.isActive && self.mainWindow.isVisible {
                self.scheduleAutoCollapseIfNeeded()
            }
        }
        store.onAppearanceChanged = { [weak self] mode in
            self?.applyAppearance(mode)
        }
        store.onHideDockIconChanged = { [weak self] hide in
            self?.applyActivationPolicy(hideDock: hide)
        }
        store.onOrbConfigChanged = { [weak self] in
            self?.syncOrbConfiguration()
        }
        hotkeyManager.onTrigger = { [weak self] action in
            self?.handleHotkeyAction(action)
        }
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func applyActivationPolicy(hideDock: Bool) {
        NSApp.setActivationPolicy(hideDock ? .accessory : .regular)
        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else if mainWindow.isVisible {
            mainWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func syncOrbConfiguration() {
        let settings = store.data.settings
        orbView?.hoverDelayMs = settings.orbHoverDelayMs
        orbView?.hoverEnabled = settings.orbHoverAction != .disabled
        orbView?.clickEnabled = settings.orbClickAction != .disabled
    }

    private func handleOrbTrigger(_ action: OrbTriggerAction, isHover: Bool) {
        switch action {
        case .openMainWindow:
            expandFromOrb(animated: true)
        case .quickNewTask:
            if isHover {
                showQuickTaskPanel()
            } else {
                toggleQuickTaskPanel()
            }
        case .disabled:
            break
        }
    }

    private func refreshHotkeys() {
        let registeredFailed = hotkeyManager.registerAll(store.allHotkeyBindings())
        let internalDuplicates = store.duplicateHotkeyActions()
        store.setFailedHotkeys(registeredFailed.union(internalDuplicates))
    }

    private func handleHotkeyAction(_ action: HotkeyAction) {
        switch action {
        case .toggleWindow:
            toggleMainWindow()
        case .newChat:
            Task { await store.openNewChat() }
        case .newTemporaryChat:
            Task { await store.openNewTemporaryChat() }
        case let .hotkeySlot(slotId):
            store.openHotkeySlot(id: slotId)
        }
    }

    // MARK: - Orb / Window Transitions

    private func shouldCollapseImmediatelyForOcclusion() -> Bool {
        let hasModal = mainWindow.attachedSheet != nil || (settingsWindow?.isVisible ?? false)
        guard !hasModal else { return false }
        return WindowOcclusionHelper.isWindowOccluded(mainWindow)
    }

    private func scheduleAutoCollapseIfNeeded() {
        cancelAutoCollapse()
        guard store.data.settings.autoCollapseEnabled,
              !store.data.settings.alwaysOnTop,
              !isCollapsedToOrb,
              !isAnimatingTransition,
              mainWindow.isVisible else {
            return
        }

        let delay = Double(max(1, store.data.settings.autoCollapseDelaySeconds))
        collapseTimerTask = Task { @MainActor [weak self] in
            // Let AppKit finish its focus-resign transition and WindowServer update stacking order.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self else { return }

            var elapsed: Double = 0
            let step: Double = 0.25

            while !Task.isCancelled {
                guard self.store.data.settings.autoCollapseEnabled,
                      !self.store.data.settings.alwaysOnTop,
                      !self.isCollapsedToOrb,
                      !self.isAnimatingTransition,
                      self.mainWindow.isVisible,
                      !NSApp.isActive else {
                    return
                }

                if self.shouldCollapseImmediatelyForOcclusion() {
                    self.collapseToOrb(animated: true)
                    return
                }

                if elapsed >= delay {
                    let hasModal = self.mainWindow.attachedSheet != nil || (self.settingsWindow?.isVisible ?? false)
                    let mouseInsideMain = self.mainWindow.frame.contains(NSEvent.mouseLocation)
                    if !hasModal && !mouseInsideMain {
                        self.collapseToOrb(animated: true)
                        return
                    }
                }

                try? await Task.sleep(for: .milliseconds(250))
                elapsed += step
            }
        }
    }

    private func cancelAutoCollapse() {
        collapseTimerTask?.cancel()
        collapseTimerTask = nil
    }

    private func collapseToOrb(animated: Bool = true) {
        guard !isCollapsedToOrb, !isAnimatingTransition else { return }
        cancelAutoCollapse()
        hideQuickTaskPanel()

        guard animated else {
            mainWindow.orderOut(nil)
            isCollapsedToOrb = true
            positionOrbPanel()
            orbPanel?.alphaValue = 1.0
            orbPanel?.orderFront(nil)
            return
        }

        isAnimatingTransition = true
        isCollapsedToOrb = true
        let originalFrame = mainWindow.frame

        positionOrbPanel()
        if let orbPanel {
            orbPanel.alphaValue = 0
            orbPanel.orderFront(nil)
        }

        let orbCenter = orbPanel.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) }
            ?? NSPoint(x: originalFrame.maxX, y: originalFrame.maxY)
        let nudged = nudgedFrame(from: originalFrame, toward: orbCenter, distance: 24)

        if let layer = mainWindow.contentView?.layer {
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = CATransform3DIdentity
            anim.toValue = centeredScaleTransform(bounds: mainWindow.contentView?.bounds ?? .zero, scale: 0.93)
            anim.duration = 0.16
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.fillMode = .forwards
            anim.isRemovedOnCompletion = false
            layer.add(anim, forKey: "castorCollapseScale")
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mainWindow.animator().alphaValue = 0
            mainWindow.animator().setFrame(nudged, display: false)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.mainWindow.orderOut(nil)
                self.mainWindow.setFrame(originalFrame, display: false)
                self.mainWindow.alphaValue = 1.0
                if let layer = self.mainWindow.contentView?.layer {
                    layer.removeAnimation(forKey: "castorCollapseScale")
                    layer.transform = CATransform3DIdentity
                }
                self.isAnimatingTransition = false
            }
        })

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self, self.isCollapsedToOrb, let orbPanel = self.orbPanel else { return }
            self.orbView?.animateIn()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                orbPanel.animator().alphaValue = 1.0
            }, completionHandler: nil)
        }
    }

    private func expandFromOrb(animated: Bool = true) {
        guard !isAnimatingTransition else { return }
        cancelAutoCollapse()
        orbView?.cancelHoverExpand()
        hideQuickTaskPanel()

        let wasCollapsed = isCollapsedToOrb
        let orbCenter = orbPanel.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) }
        let targetFrame: NSRect
        if store.data.settings.mainWindowOpenPosition == .nearOrb, orbPanel != nil {
            targetFrame = computeMainWindowNearOrbFrame(size: mainWindow.frame.size)
        } else {
            targetFrame = mainWindow.frame
        }

        guard wasCollapsed, animated else {
            orbPanel?.orderOut(nil)
            orbPanel?.alphaValue = 1.0
            isCollapsedToOrb = false
            if !mainWindow.isOnActiveSpace {
                mainWindow.orderOut(nil)
            }
            mainWindow.setFrame(targetFrame, display: true)
            mainWindow.alphaValue = 1.0
            mainWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            store.syncWithDatabaseNow()
            return
        }

        isAnimatingTransition = true
        isCollapsedToOrb = false

        if let orbPanel, orbPanel.isVisible {
            orbView?.animateOut()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.10
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                orbPanel.animator().alphaValue = 0
            }, completionHandler: { [weak orbPanel] in
                Task { @MainActor in
                    orbPanel?.orderOut(nil)
                    orbPanel?.alphaValue = 1.0
                }
            })
        }

        let startCenter = orbCenter ?? NSPoint(x: targetFrame.maxX, y: targetFrame.maxY)
        let startFrame = nudgedFrame(from: targetFrame, toward: startCenter, distance: 18)

        if !mainWindow.isOnActiveSpace {
            mainWindow.orderOut(nil)
        }
        mainWindow.setFrame(startFrame, display: false)
        mainWindow.alphaValue = 0
        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if let layer = mainWindow.contentView?.layer {
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = centeredScaleTransform(bounds: mainWindow.contentView?.bounds ?? .zero, scale: 0.94)
            anim.toValue = CATransform3DIdentity
            anim.duration = 0.16
            anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.transform = CATransform3DIdentity
            layer.add(anim, forKey: "castorExpandScale")
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            mainWindow.animator().alphaValue = 1.0
            mainWindow.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.mainWindow.alphaValue = 1.0
                if let layer = self.mainWindow.contentView?.layer {
                    layer.removeAnimation(forKey: "castorExpandScale")
                    layer.transform = CATransform3DIdentity
                }
                self.isAnimatingTransition = false
            }
        })

        store.syncWithDatabaseNow()
    }

    private func computeMainWindowNearOrbFrame(size: NSSize) -> NSRect {
        guard let orbFrame = orbPanel?.frame,
              let visible = (orbPanel?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            return mainWindow.frame
        }
        let margin: CGFloat = 10
        let x: CGFloat
        if orbFrame.minX - size.width - margin >= visible.minX {
            x = orbFrame.minX - size.width - margin
        } else {
            x = min(orbFrame.maxX + margin, visible.maxX - size.width - margin)
        }
        var y = orbFrame.maxY - size.height
        y = min(max(y, visible.minY + margin), visible.maxY - size.height - margin)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func nudgedFrame(from rect: NSRect, toward point: NSPoint, distance: CGFloat) -> NSRect {
        let dx = point.x - rect.midX
        let dy = point.y - rect.midY
        let len = hypot(dx, dy)
        guard len > 1 else { return rect }
        return rect.offsetBy(dx: dx / len * distance, dy: dy / len * distance)
    }

    private func centeredScaleTransform(bounds: CGRect, scale: CGFloat) -> CATransform3D {
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    private func toggleMainWindow() {
        if isCollapsedToOrb || !mainWindow.isVisible || !mainWindow.isOnActiveSpace {
            expandFromOrb()
        } else if NSApp.isActive {
            collapseToOrb()
        } else {
            expandFromOrb()
        }
    }

    private func positionOrbPanel() {
        guard let orbPanel else { return }
        let screen = mainWindow.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }

        let defaults = UserDefaults.standard
        let origin: NSPoint
        if defaults.object(forKey: OrbInteractiveView.originXKey) != nil,
           defaults.object(forKey: OrbInteractiveView.originYKey) != nil {
            let savedX = CGFloat(defaults.double(forKey: OrbInteractiveView.originXKey))
            let savedY = CGFloat(defaults.double(forKey: OrbInteractiveView.originYKey))
            let clampedX = min(max(savedX, visible.minX), visible.maxX - OrbPanel.panelSize)
            let clampedY = min(max(savedY, visible.minY), visible.maxY - OrbPanel.panelSize)
            origin = NSPoint(x: clampedX, y: clampedY)
        } else {
            origin = NSPoint(
                x: visible.maxX - OrbPanel.panelSize - 18,
                y: visible.maxY - OrbPanel.panelSize - 72
            )
        }
        orbPanel.setFrameOrigin(origin)
    }

    private func toggleQuickTaskPanel() {
        if let quickTaskPanel, quickTaskPanel.isVisible {
            hideQuickTaskPanel()
            return
        }
        showQuickTaskPanel()
    }

    private func showQuickTaskPanel() {
        orbView?.cancelHoverExpand()

        let popoverView = QuickTaskPopoverView(
            store: store,
            onOpenMainWindow: { [weak self] in self?.expandFromOrb() },
            onDismiss: { [weak self] in self?.hideQuickTaskPanel() }
        )
        let controller = NSHostingController(rootView: popoverView)

        let panel = quickTaskPanel ?? QuickTaskPanel()
        panel.onEscapePressed = { [weak self] in self?.hideQuickTaskPanel() }
        panel.delegate = self
        panel.contentViewController = controller
        self.quickTaskPanel = panel

        let fitting = controller.view.fittingSize
        let size = NSSize(width: max(312, fitting.width), height: max(120, fitting.height))
        panel.setContentSize(size)

        if let orbFrame = orbPanel?.frame,
           let visible = (orbPanel?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let margin: CGFloat = 8
            var x: CGFloat
            if orbFrame.minX - size.width - margin >= visible.minX {
                x = orbFrame.minX - size.width - margin
            } else {
                x = min(orbFrame.maxX + margin, visible.maxX - size.width - margin)
            }
            var y = orbFrame.maxY - size.height
            y = min(max(y, visible.minY + margin), visible.maxY - size.height - margin)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }
    }

    private func hideQuickTaskPanel() {
        quickTaskPanel?.orderOut(nil)
    }

    // MARK: - Settings & Menu

    @objc private func openSettingsAction() {
        openSettings()
    }

    private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(store: store) { [weak self] recording in
                if recording {
                    self?.hotkeyManager.suspendAll()
                } else {
                    let failed = self?.hotkeyManager.resumeAll() ?? []
                    self?.store.setFailedHotkeys(failed)
                }
            }
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 470),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.minSize = NSSize(width: 480, height: 400)
            window.title = "Castor 设置"
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentViewController = controller
            window.isReleasedWhenClosed = false
            window.center()
            self.settingsWindow = window
        }

        if let settingsWindow, !settingsWindow.isOnActiveSpace {
            settingsWindow.orderOut(nil)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "隐藏 Castor", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "退出 Castor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}
