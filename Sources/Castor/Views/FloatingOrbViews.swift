import AppKit
import CastorCore
import Observation
import SwiftUI

// MARK: - Orb Window & Interactive NSView

final class OrbPanel: NSPanel {
    static let panelSize: CGFloat = 58
    static let orbSize: CGFloat = 44

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelSize, height: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
    }
}

@MainActor
@Observable
final class OrbVisualState {
    var isHovered = false
    var isPressed = false
    var hoverProgress: CGFloat = 0
    var appearScale: CGFloat = 1.0
}

private struct OrbVisualView: View {
    let state: OrbVisualState

    var body: some View {
        ZStack {
            Circle()
                .fill(CastorTheme.surfaceElevated)
                .frame(width: OrbPanel.orbSize, height: OrbPanel.orbSize)
                .shadow(color: .black.opacity(state.isHovered ? 0.34 : 0.24), radius: state.isHovered ? 8 : 5, y: 2)
                .overlay(
                    Circle()
                        .strokeBorder(
                            state.isHovered ? CastorTheme.accent.opacity(0.45) : CastorTheme.border,
                            lineWidth: 1
                        )
                )
                .overlay(
                    Circle()
                        .trim(from: 0, to: state.hoverProgress)
                        .stroke(
                            CastorTheme.sparkleGradient,
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                )

            GeminiSparkleIcon(size: 22)
                .scaleEffect(state.isPressed ? 0.92 : (state.isHovered ? 1.06 : 1.0))
        }
        .frame(width: OrbPanel.panelSize, height: OrbPanel.panelSize)
        .scaleEffect(state.appearScale * (state.isPressed ? 0.94 : 1.0))
        .animation(.easeOut(duration: 0.14), value: state.isHovered)
        .animation(.easeOut(duration: 0.10), value: state.isPressed)
    }
}

private final class NonHitTestingHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class OrbInteractiveView: NSView {
    static let originXKey = "CastorOrbOriginX"
    static let originYKey = "CastorOrbOriginY"

    private let visualState = OrbVisualState()
    private let hostingView: NonHitTestingHostingView<OrbVisualView>
    private var trackingAreaRef: NSTrackingArea?
    private var hoverTask: Task<Void, Never>?

    private var isMouseDown = false
    private var isDragging = false
    private var dragStartMouseScreen: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero

    var hoverDelayMs: Int = 400
    var hoverEnabled: Bool = true
    var clickEnabled: Bool = true

    var onHoverTrigger: (() -> Void)?
    var onClickTrigger: (() -> Void)?
    var onOpenMainWindow: (() -> Void)?
    var onOpenQuickTask: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?

    override init(frame frameRect: NSRect) {
        self.hostingView = NonHitTestingHostingView(rootView: OrbVisualView(state: visualState))
        super.init(frame: frameRect)
        wantsLayer = true
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseEntered(with event: NSEvent) {
        visualState.isHovered = true
        scheduleHoverTrigger()
    }

    override func mouseExited(with event: NSEvent) {
        cancelHoverExpand()
        visualState.isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        cancelHoverExpand()
        isMouseDown = true
        isDragging = false
        visualState.isPressed = true
        dragStartMouseScreen = NSEvent.mouseLocation
        dragStartWindowOrigin = window?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard isMouseDown, let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouseScreen.x
        let dy = current.y - dragStartMouseScreen.y

        if !isDragging && hypot(dx, dy) > 4 {
            isDragging = true
        }

        if isDragging {
            var newOrigin = NSPoint(
                x: dragStartWindowOrigin.x + dx,
                y: dragStartWindowOrigin.y + dy
            )
            if let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                newOrigin.x = min(max(newOrigin.x, visible.minX), visible.maxX - window.frame.width)
                newOrigin.y = min(max(newOrigin.y, visible.minY), visible.maxY - window.frame.height)
            }
            window.setFrameOrigin(newOrigin)
        }
    }

    override func mouseUp(with event: NSEvent) {
        isMouseDown = false
        visualState.isPressed = false

        if isDragging {
            isDragging = false
            if let origin = window?.frame.origin {
                UserDefaults.standard.set(Double(origin.x), forKey: Self.originXKey)
                UserDefaults.standard.set(Double(origin.y), forKey: Self.originYKey)
            }
            return
        }

        let localPoint = convert(event.locationInWindow, from: nil)
        if clickEnabled && bounds.contains(localPoint) {
            onClickTrigger?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        cancelHoverExpand()
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开主窗口", action: #selector(handleOpenMain), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let quickItem = NSMenuItem(title: "快速新建任务…", action: #selector(handleQuickClick), keyEquivalent: "")
        quickItem.target = self
        menu.addItem(quickItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出 Castor", action: #selector(handleQuit), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    func cancelHoverExpand() {
        hoverTask?.cancel()
        hoverTask = nil
        withAnimation(.easeOut(duration: 0.15)) {
            visualState.hoverProgress = 0
        }
    }

    func animateIn() {
        visualState.isHovered = false
        visualState.isPressed = false
        visualState.hoverProgress = 0
        visualState.appearScale = 0.62
        withAnimation(.spring(response: 0.22, dampingFraction: 0.76)) {
            visualState.appearScale = 1.0
        }
    }

    func animateOut() {
        withAnimation(.easeIn(duration: 0.11)) {
            visualState.appearScale = 0.68
        }
    }

    private func scheduleHoverTrigger() {
        hoverTask?.cancel()
        hoverTask = nil
        visualState.hoverProgress = 0
        guard hoverEnabled else { return }

        let delayMs = max(150, hoverDelayMs)
        let durationSeconds = Double(delayMs) / 1000.0
        withAnimation(.linear(duration: durationSeconds)) {
            visualState.hoverProgress = 1.0
        }
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self, !self.isMouseDown, !self.isDragging, self.hoverEnabled else { return }
            self.onHoverTrigger?()
        }
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleQuickClick() { onOpenQuickTask?() }
    @objc private func handleOpenSettings() { onOpenSettings?() }
    @objc private func handleQuit() { onQuit?() }
}

// MARK: - Quick Task Launcher Panel & Popover

final class QuickTaskPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 312, height: 220),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

struct QuickTaskPopoverView: View {
    let store: WorkspaceStore
    let onOpenMainWindow: () -> Void
    let onDismiss: () -> Void

    @State private var selectedProjectId: UUID?
    @State private var taskTitle: String = ""
    @FocusState private var isTitleFocused: Bool

    private var validProjects: [Project] {
        let allValid = store.orderedProjects.filter { store.canStartNewTask(in: $0) }
        let nonArchived = allValid.filter { $0.tier != .archived }
        return nonArchived.isEmpty ? allValid : nonArchived
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 5) {
                    GeminiSparkleIcon(size: 14)
                    Text("快速新建任务")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CastorTheme.textPrimary)
                }

                Spacer()

                Button {
                    onDismiss()
                    onOpenMainWindow()
                } label: {
                    Text("打开主窗口")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CastorTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(CastorTheme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if validProjects.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("请先在主窗口创建项目并绑定至少一个文件夹。")
                        .font(.system(size: 12))
                        .foregroundStyle(CastorTheme.textSecondary)
                    Button {
                        onDismiss()
                        onOpenMainWindow()
                    } label: {
                        Text("去主窗口设置")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CastorTheme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(CastorTheme.accentSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("选择项目")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CastorTheme.textSecondary)

                    TagFlowLayout(spacing: 6) {
                        ForEach(validProjects) { project in
                            let isSelected = selectedProjectId == project.id
                            let validCount = store.validFolderPaths(for: project).count
                            Button {
                                selectedProjectId = project.id
                                store.setLastSelectedProjectId(project.id)
                                isTitleFocused = true
                            } label: {
                                HStack(spacing: 4) {
                                    if project.tier == .pinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(CastorTheme.accent)
                                    }
                                    Text(project.name)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                    Text("\(validCount)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(isSelected ? CastorTheme.accent : CastorTheme.textTertiary)
                                }
                                .foregroundStyle(isSelected ? CastorTheme.accent : CastorTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    isSelected ? CastorTheme.accentSurface : CastorTheme.surface,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        isSelected ? CastorTheme.accent.opacity(0.7) : CastorTheme.border,
                                        lineWidth: 1
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("输入任务名，回车直接发起…", text: $taskTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(CastorTheme.textPrimary)
                        .focused($isTitleFocused)
                        .onSubmit { launch() }

                    Button {
                        launch()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(selectedProjectId == nil ? CastorTheme.textTertiary : CastorTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedProjectId == nil)
                    .help("立即在 Gemini 中发起任务")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(CastorTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(CastorTheme.border, lineWidth: 1))
            }
        }
        .padding(14)
        .frame(width: 312)
        .background(CastorTheme.canvas, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(CastorTheme.border, lineWidth: 1))
        .onAppear {
            syncDefaultProjectSelection()
            isTitleFocused = true
        }
    }

    private func syncDefaultProjectSelection() {
        let validIDs = Set(validProjects.map(\.id))
        if let last = store.data.settings.lastSelectedProjectId, validIDs.contains(last) {
            selectedProjectId = last
        } else {
            selectedProjectId = validProjects.first?.id
        }
    }

    private func launch() {
        guard let projectId = selectedProjectId ?? validProjects.first?.id else { return }
        let titleToUse = taskTitle
        taskTitle = ""
        onDismiss()
        Task {
            await store.startNewTask(in: projectId, title: titleToUse)
        }
    }
}
