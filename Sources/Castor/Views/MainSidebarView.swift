import AppKit
import CastorCore
import SwiftUI
import UniformTypeIdentifiers

struct MainSidebarView: View {
    @Bindable var store: WorkspaceStore
    let onOpenSettings: () -> Void
    let onCollapseToOrb: () -> Void
    let onRecordingStateChanged: (Bool) -> Void

    @State private var searchText: String = ""
    @State private var activeSheet: ActiveSheet?
    @State private var draggingProjectId: UUID?
    @State private var draggingPinnedChatId: UUID?

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredVisibleSlots: [HotkeySlot] {
        let slots = store.visibleHotkeySlots
        guard !trimmedQuery.isEmpty else { return slots }
        return slots.filter { slot in
            store.pinnedChat(for: slot)?.title.localizedCaseInsensitiveContains(trimmedQuery) ?? false
        }
    }

    private var filteredUnboundPinnedChats: [PinnedChat] {
        let chats = store.unboundPinnedChats
        guard !trimmedQuery.isEmpty else { return chats }
        return chats.filter {
            $0.title.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var pinnedLayoutToken: [String] {
        filteredVisibleSlots.map { "\($0.id.uuidString):\($0.pinnedChatId?.uuidString ?? "-"):\(store.pinnedChat(for: $0)?.status.rawValue ?? "-")" }
            + filteredUnboundPinnedChats.map { "\($0.id.uuidString):\($0.status.rawValue)" }
    }

    private var filteredProjects: [Project] {
        let base = store.orderedProjects
        guard !trimmedQuery.isEmpty else { return base }
        return base.compactMap { project in
            let projectMatches = project.name.localizedCaseInsensitiveContains(trimmedQuery)
            let folderMatches = project.folderPaths.contains {
                URL(fileURLWithPath: $0).lastPathComponent.localizedCaseInsensitiveContains(trimmedQuery)
            }
            let matchingChats = project.chats.filter {
                $0.status != .deletedInGemini && $0.title.localizedCaseInsensitiveContains(trimmedQuery)
            }
            if projectMatches || folderMatches {
                return project
            }
            if !matchingChats.isEmpty {
                var copy = project
                copy.chats = matchingChats
                copy.isExpanded = true
                return copy
            }
            return nil
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            CastorTheme.canvas
                .ignoresSafeArea()

            VStack(spacing: 0) {
                integratedHeader
                searchPill
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        pinnedSection
                        projectsSection
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
                }
            }
            .ignoresSafeArea(.container, edges: .top)

            if let toast = store.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(CastorTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(CastorTheme.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(CastorTheme.border, lineWidth: 1))
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: store.toastMessage)
        .frame(minWidth: 410, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
        }
    }

    // MARK: - Integrated Header

    private var integratedHeader: some View {
        HStack(spacing: 6) {
            Spacer()
                .frame(width: 72)

            HStack(spacing: 5) {
                GeminiSparkleIcon(size: 15)
                Text("Castor")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(CastorTheme.textPrimary)
            }

            Spacer()

            Button {
                store.syncWithDatabaseNow()
            } label: {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(statusHelpText)

            Button {
                store.setAlwaysOnTop(!store.data.settings.alwaysOnTop)
            } label: {
                Image(systemName: store.data.settings.alwaysOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 12.5))
                    .foregroundStyle(store.data.settings.alwaysOnTop ? CastorTheme.accent : CastorTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                store.data.settings.alwaysOnTop
                ? "已固定并置顶（点击取消后失焦可自动收起为悬浮点）"
                : "固定窗口并置顶（当前失焦后会自动收起为悬浮点）"
            )

            Button {
                onCollapseToOrb()
            } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CastorTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("立即收起为悬浮点")

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CastorTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设置 (⌘,)")

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12))
                    .foregroundStyle(CastorTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("退出 Castor (⌘Q)")
        }
        .padding(.trailing, 12)
        .frame(height: 38)
        .background(WindowDragArea())
    }

    // MARK: - Search Pill

    private var searchPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(CastorTheme.textSecondary)
            TextField("搜索项目或任务…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(CastorTheme.textPrimary)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(CastorTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(CastorTheme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(CastorTheme.border, lineWidth: 1))
    }

    private var statusColor: Color {
        switch store.databaseStatus {
        case .connected: return CastorTheme.success
        case .notFound: return CastorTheme.warning
        case .error: return CastorTheme.danger
        }
    }

    private var statusHelpText: String {
        switch store.databaseStatus {
        case let .connected(count, path):
            return "缓存库已同步（\(count) 条有效对话）\n\(path)\n点击立即刷新"
        case .notFound:
            return "未检测到 Gemini 本地缓存库，可在设置中手动指定；仍可粘贴链接导入"
        case let .error(msg):
            return "缓存库读取错误: \(msg)"
        }
    }

    // MARK: - Section A: Pinned Chats (Compact)

    private var newChatHelpText: String {
        if let hotkey = store.data.settings.newChatHotkey {
            return "直接新开 Gemini 普通对话（不记录到常用区）（\(hotkey.displayString)）"
        }
        return "直接新开 Gemini 普通对话（不记录到常用区）"
    }

    private var newTempChatHelpText: String {
        if let hotkey = store.data.settings.newTemporaryChatHotkey {
            return "直接新开 Gemini 临时对话（不记录到常用区）（\(hotkey.displayString)）"
        }
        return "直接新开 Gemini 临时对话（不记录到常用区）"
    }

    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("常用对话")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CastorTheme.textSecondary)

                Spacer()

                HStack(spacing: 5) {
                    Button {
                        activeSheet = .importPinned
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                            Text("常用")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(CastorTheme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(CastorTheme.accentSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("先起名新建常用对话并自动绑定，或粘贴已有链接导入")

                    Button {
                        Task { await store.openNewChat() }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                            Text("新开")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(CastorTheme.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(CastorTheme.surfaceElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(newChatHelpText)

                    Button {
                        Task { await store.openNewTemporaryChat() }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                            Text("临时")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(CastorTheme.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(CastorTheme.surfaceElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(newTempChatHelpText)
                }
            }
            .padding(.horizontal, 4)

            if !filteredVisibleSlots.isEmpty || !filteredUnboundPinnedChats.isEmpty {
                TagFlowLayout(spacing: 6) {
                    ForEach(filteredVisibleSlots) { slot in
                        let boundChat = store.pinnedChat(for: slot)
                        HotkeySlotChipView(
                            slot: slot,
                            boundChat: boundChat,
                            isMissing: boundChat.map { store.missingPinnedChatIDs.contains($0.id) } ?? false,
                            hasConflict: store.failedHotkeys.contains(.hotkeySlot(slot.id)),
                            draggingPinnedChatId: $draggingPinnedChatId,
                            store: store,
                            onOpen: {
                                if let boundChat {
                                    store.openPinnedChat(boundChat)
                                }
                            },
                            onUnbind: {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    store.unbindHotkeySlot(id: slot.id)
                                }
                            },
                            onReplaceID: {
                                if let boundChat {
                                    activeSheet = .replacePinnedChat(pinnedId: boundChat.id, currentTitle: boundChat.title)
                                }
                            },
                            onRename: {
                                if let boundChat {
                                    activeSheet = .renamePinnedChat(pinnedId: boundChat.id, currentTitle: boundChat.title)
                                }
                            },
                            onCopyURL: {
                                if let boundChat {
                                    copyWebURL(for: boundChat.conversationId)
                                }
                            },
                            onRemove: {
                                if let boundChat {
                                    store.removePinnedChat(id: boundChat.id)
                                }
                            }
                        )
                    }

                    ForEach(filteredUnboundPinnedChats) { pinned in
                        PinnedPillView(
                            pinned: pinned,
                            isMissing: store.missingPinnedChatIDs.contains(pinned.id),
                            availableSlots: store.visibleHotkeySlots,
                            store: store,
                            draggingPinnedChatId: $draggingPinnedChatId,
                            onOpen: { store.openPinnedChat(pinned) },
                            onBindToSlot: { slotId in
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    store.bindPinnedChat(pinned.id, toSlot: slotId)
                                }
                            },
                            onReplaceID: {
                                activeSheet = .replacePinnedChat(pinnedId: pinned.id, currentTitle: pinned.title)
                            },
                            onRename: {
                                activeSheet = .renamePinnedChat(pinnedId: pinned.id, currentTitle: pinned.title)
                            },
                            onCopyURL: { copyWebURL(for: pinned.conversationId) },
                            onRemove: { store.removePinnedChat(id: pinned.id) }
                        )
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.86), value: pinnedLayoutToken)
            }
        }
    }

    // MARK: - Section B: Projects

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("项目")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CastorTheme.textSecondary)
                Spacer()
                Button {
                    activeSheet = .newProject
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("项目")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(CastorTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3.5)
                    .background(CastorTheme.accentSurface, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            if filteredProjects.isEmpty {
                if store.data.projects.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 20))
                            .foregroundStyle(CastorTheme.accent)
                        Text("创建一个项目并绑定本地文件夹，即可一键发起带上下文的任务对话。")
                            .font(.system(size: 12))
                            .foregroundStyle(CastorTheme.textSecondary)
                            .multilineTextAlignment(.center)
                        Button {
                            activeSheet = .newProject
                        } label: {
                            Text("新建项目")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(CastorTheme.accent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(CastorTheme.accentSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background(CastorTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(CastorTheme.border, lineWidth: 1))
                } else {
                    Text("无匹配项目或任务")
                        .font(.system(size: 12))
                        .foregroundStyle(CastorTheme.textSecondary)
                        .padding(.horizontal, 4)
                }
            } else {
                let activeProjects = filteredProjects.filter { $0.tier != .archived }
                let archivedProjects = filteredProjects.filter { $0.tier == .archived }

                VStack(spacing: 8) {
                    ForEach(activeProjects) { project in
                        projectCard(for: project)
                    }

                    if !archivedProjects.isEmpty {
                        HStack(spacing: 6) {
                            Text("已归档")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(CastorTheme.textTertiary)
                            Rectangle()
                                .fill(CastorTheme.border)
                                .frame(height: 1)
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, activeProjects.isEmpty ? 0 : 4)

                        ForEach(archivedProjects) { project in
                            projectCard(for: project)
                        }
                    }
                }
            }
        }
    }

    private func projectCard(for project: Project) -> some View {
        ProjectCardView(
            project: project,
            allProjects: store.orderedProjects,
            store: store,
            draggingProjectId: $draggingProjectId,
            onNewTask: { activeSheet = .newTask(projectId: project.id) },
            onRenameProject: {
                activeSheet = .renameProject(projectId: project.id, currentName: project.name)
            },
            onImportChat: { activeSheet = .importToProject(projectId: project.id) },
            onRebindChat: { chat in
                activeSheet = .rebindProjectChat(
                    projectId: project.id,
                    chatId: chat.id,
                    currentTitle: chat.title
                )
            },
            onRenameChat: { chat in
                activeSheet = .renameProjectChat(
                    projectId: project.id,
                    chatId: chat.id,
                    currentTitle: chat.title
                )
            },
            onCopyWebURL: { cid in copyWebURL(for: cid) }
        )
    }

    // MARK: - Sheet Builder

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case let .newTask(projectId):
            if let project = store.data.projects.first(where: { $0.id == projectId }) {
                NewTaskSheet(project: project, store: store) { activeSheet = nil }
            }
        case .newProject:
            NewProjectSheet(store: store) { activeSheet = nil }
        case let .renameProject(projectId, currentName):
            NameEditorSheet(
                heading: "重命名项目",
                placeholder: "项目名称",
                initialValue: currentName,
                onSave: { name in store.renameProject(id: projectId, name: name) },
                onDismiss: { activeSheet = nil }
            )
        case let .importToProject(projectId):
            let name = store.data.projects.first(where: { $0.id == projectId })?.name ?? "项目"
            ImportChatSheet(mode: .importToProject(projectId: projectId, projectName: name), store: store) {
                activeSheet = nil
            }
        case .importPinned:
            AddPinnedChatSheet(store: store) { activeSheet = nil }
        case let .rebindProjectChat(projectId, chatId, currentTitle):
            ImportChatSheet(
                mode: .rebindProjectChat(projectId: projectId, chatId: chatId, currentTitle: currentTitle),
                store: store
            ) {
                activeSheet = nil
            }
        case let .replacePinnedChat(pinnedId, currentTitle):
            ImportChatSheet(mode: .replacePinnedChat(pinnedId: pinnedId, currentTitle: currentTitle), store: store) {
                activeSheet = nil
            }
        case let .renameProjectChat(projectId, chatId, currentTitle):
            NameEditorSheet(
                heading: "重命名任务",
                placeholder: "任务名称",
                initialValue: currentTitle,
                onSave: { name in store.renameProjectChat(projectId: projectId, chatId: chatId, title: name) },
                onDismiss: { activeSheet = nil }
            )
        case let .renamePinnedChat(pinnedId, currentTitle):
            NameEditorSheet(
                heading: "重命名常用对话",
                placeholder: "名称",
                initialValue: currentTitle,
                onSave: { name in store.renamePinnedChat(id: pinnedId, title: name) },
                onDismiss: { activeSheet = nil }
            )
        }
    }

    private func copyWebURL(for conversationId: String) {
        guard let url = URLParser.webURL(for: conversationId) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        store.showToast("已复制网页链接")
    }
}

// MARK: - Window Drag Area

private struct WindowDragArea: NSViewRepresentable {
    final class DragNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

// MARK: - Pinned Hotkey Slot & Pill

private struct HotkeySlotChipView: View {
    let slot: HotkeySlot
    let boundChat: PinnedChat?
    let isMissing: Bool
    let hasConflict: Bool
    @Binding var draggingPinnedChatId: UUID?
    let store: WorkspaceStore
    let onOpen: () -> Void
    let onUnbind: () -> Void
    let onReplaceID: () -> Void
    let onRename: () -> Void
    let onCopyURL: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            if let boundChat {
                boundContent(chat: boundChat)
                    .onDrag {
                        isHovered = false
                        draggingPinnedChatId = boundChat.id
                        return NSItemProvider(object: "castor-pinned:\(boundChat.id.uuidString)" as NSString)
                    }
                    .contextMenu {
                        if boundChat.isPending {
                            Button("手动绑定链接 / ID…", action: onReplaceID)
                            Button("移出快捷键槽位", action: onUnbind)
                            Button("重命名…", action: onRename)
                            Divider()
                            Button("取消并移除", role: .destructive) {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    store.cancelPendingPinnedChat(id: boundChat.id)
                                }
                            }
                        } else {
                            Button("打开对话", action: onOpen)
                            Button("移出快捷键槽位", action: onUnbind)
                            Button("原地替换链接 / ID…", action: onReplaceID)
                            Button("重命名…", action: onRename)
                            Button("复制网页链接", action: onCopyURL)
                            Divider()
                            Button("移除常用对话", role: .destructive, action: onRemove)
                        }
                    }
            } else {
                emptyContent
            }
        }
        .onDrop(
            of: [.utf8PlainText, .plainText],
            delegate: HotkeySlotDropDelegate(
                slotId: slot.id,
                boundChatId: boundChat?.id,
                draggingPinnedChatId: $draggingPinnedChatId,
                isDropTargeted: $isDropTargeted,
                store: store
            )
        )
    }

    private func boundContent(chat: PinnedChat) -> some View {
        HStack(spacing: 6) {
            Text(slot.binding.displayString)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(hasConflict ? CastorTheme.danger : CastorTheme.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    hasConflict ? CastorTheme.dangerSurface : CastorTheme.accentSurface,
                    in: Capsule()
                )

            if chat.isPending {
                if store.isActivelyCapturing(chatId: chat.id) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.62)
                } else {
                    Circle()
                        .fill(CastorTheme.warning)
                        .frame(width: 5, height: 5)
                }
            }

            Text(chat.title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(CastorTheme.textPrimary)
                .lineLimit(1)

            if chat.isPending {
                Text(store.isActivelyCapturing(chatId: chat.id) ? "待发送" : "待绑定")
                    .font(.system(size: 10))
                    .foregroundStyle(CastorTheme.textTertiary)

                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.cancelPendingPinnedChat(id: chat.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(CastorTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("取消并移除")
            } else {
                if isMissing {
                    Circle()
                        .fill(CastorTheme.warning)
                        .frame(width: 5, height: 5)
                        .help("本地缓存未命中，如已在 Gemini 中重开可右键原地替换 ID")
                }

                if isHovered && draggingPinnedChatId == nil {
                    Button(action: onUnbind) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(CastorTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("移出快捷键槽位")
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 9)
        .frame(height: 28)
        .contentShape(Capsule())
        .background(isHovered ? CastorTheme.surfaceHover : CastorTheme.surface, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                isDropTargeted ? CastorTheme.accent : (hasConflict ? CastorTheme.danger : CastorTheme.border),
                lineWidth: (isDropTargeted || hasConflict) ? 1.3 : 1
            )
        )
        .scaleEffect(isDropTargeted ? 1.03 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isDropTargeted)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
            if NSEvent.pressedMouseButtons == 0 && draggingPinnedChatId != nil {
                draggingPinnedChatId = nil
            }
        }
        .onTapGesture(perform: onOpen)
        .help(hasConflict ? "快捷键 \(slot.binding.displayString) 注册失败或重复，请前往设置调整" : "\(slot.binding.displayString) 快速打开「\(chat.title)」")
    }

    private var emptyContent: some View {
        HStack(spacing: 5) {
            Text(slot.binding.displayString)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(hasConflict ? CastorTheme.danger : CastorTheme.textSecondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(CastorTheme.surfaceElevated, in: Capsule())

            Text("拖入对话")
                .font(.system(size: 11.5))
                .foregroundStyle(isDropTargeted ? CastorTheme.accent : CastorTheme.textTertiary)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 28)
        .contentShape(Capsule())
        .background(
            isDropTargeted ? CastorTheme.accentSurface.opacity(0.45) : CastorTheme.surface.opacity(0.45),
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(
                isDropTargeted ? CastorTheme.accent : (hasConflict ? CastorTheme.danger : CastorTheme.border),
                style: StrokeStyle(lineWidth: (isDropTargeted || hasConflict) ? 1.3 : 1, dash: (isDropTargeted || hasConflict) ? [] : [4, 3])
            )
        )
        .scaleEffect(isDropTargeted ? 1.03 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isDropTargeted)
        .help(hasConflict ? "快捷键 \(slot.binding.displayString) 注册失败或重复，请前往设置调整" : "将常用对话拖入此槽位，即可用 \(slot.binding.displayString) 呼出")
    }
}

private struct HotkeySlotDropDelegate: DropDelegate {
    let slotId: UUID
    let boundChatId: UUID?
    @Binding var draggingPinnedChatId: UUID?
    @Binding var isDropTargeted: Bool
    let store: WorkspaceStore

    func validateDrop(info: DropInfo) -> Bool {
        if let dragging = draggingPinnedChatId, dragging == boundChatId {
            return false
        }
        return draggingPinnedChatId != nil || info.hasItemsConforming(to: [.utf8PlainText, .plainText])
    }

    func dropEntered(info: DropInfo) {
        if validateDrop(info: info) {
            withAnimation(.easeOut(duration: 0.12)) {
                isDropTargeted = true
            }
        }
    }

    func dropExited(info: DropInfo) {
        withAnimation(.easeOut(duration: 0.12)) {
            isDropTargeted = false
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if let dragging = draggingPinnedChatId, dragging == boundChatId {
            return DropProposal(operation: .cancel)
        }
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(.easeOut(duration: 0.12)) {
            isDropTargeted = false
        }
        if let chatId = draggingPinnedChatId {
            draggingPinnedChatId = nil
            guard chatId != boundChatId else { return false }
            let targetStore = store
            let targetSlotId = slotId
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        targetStore.bindPinnedChat(chatId, toSlot: targetSlotId)
                    }
                }
            }
            return true
        }

        let providers = info.itemProviders(for: [.utf8PlainText, .plainText])
        guard let provider = providers.first else { return false }
        let targetStore = store
        let targetSlotId = slotId
        let targetBoundChatId = boundChatId
        provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
            let raw: String?
            if let str = item as? String {
                raw = str
            } else if let data = item as? Data {
                raw = String(data: data, encoding: .utf8)
            } else {
                raw = nil
            }
            guard let raw,
                  raw.hasPrefix("castor-pinned:"),
                  let chatId = UUID(uuidString: String(raw.dropFirst("castor-pinned:".count))),
                  chatId != targetBoundChatId else {
                return
            }
            Task { @MainActor in
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    targetStore.bindPinnedChat(chatId, toSlot: targetSlotId)
                }
                draggingPinnedChatId = nil
            }
        }
        return true
    }
}

private struct PinnedPillView: View {
    let pinned: PinnedChat
    let isMissing: Bool
    let availableSlots: [HotkeySlot]
    let store: WorkspaceStore
    @Binding var draggingPinnedChatId: UUID?
    let onOpen: () -> Void
    let onBindToSlot: (UUID) -> Void
    let onReplaceID: () -> Void
    let onRename: () -> Void
    let onCopyURL: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            if pinned.isPending {
                if store.isActivelyCapturing(chatId: pinned.id) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.62)
                } else {
                    Circle()
                        .fill(CastorTheme.warning)
                        .frame(width: 5, height: 5)
                }
            } else {
                GeminiSparkleIcon(size: 12)
            }

            Text(pinned.title)
                .font(.system(size: 12.5))
                .foregroundStyle(CastorTheme.textPrimary)
                .lineLimit(1)

            if pinned.isPending {
                Text(store.isActivelyCapturing(chatId: pinned.id) ? "待发送" : "待绑定")
                    .font(.system(size: 10))
                    .foregroundStyle(CastorTheme.textTertiary)

                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.cancelPendingPinnedChat(id: pinned.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(CastorTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("取消并移除")
            } else if isMissing {
                Circle()
                    .fill(CastorTheme.warning)
                    .frame(width: 5, height: 5)
                    .help("本地缓存未命中，如已在 Gemini 中重开可右键原地替换 ID")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .contentShape(Capsule())
        .background(isHovered ? CastorTheme.surfaceHover : CastorTheme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(CastorTheme.border, lineWidth: 1))
        .onHover { hovering in
            isHovered = hovering
            if NSEvent.pressedMouseButtons == 0 && draggingPinnedChatId != nil {
                draggingPinnedChatId = nil
            }
        }
        .onTapGesture(perform: onOpen)
        .onDrag {
            isHovered = false
            draggingPinnedChatId = pinned.id
            return NSItemProvider(object: "castor-pinned:\(pinned.id.uuidString)" as NSString)
        }
        .contextMenu {
            if pinned.isPending {
                Button("手动绑定链接 / ID…", action: onReplaceID)
                if !availableSlots.isEmpty {
                    Menu("绑定到快捷键槽位") {
                        ForEach(availableSlots) { slot in
                            let currentTitle = store.pinnedChat(for: slot)?.title
                            let label = currentTitle.map { "\(slot.binding.displayString)（当前：\($0)）" }
                                ?? "\(slot.binding.displayString)（空）"
                            Button(label) {
                                onBindToSlot(slot.id)
                            }
                        }
                    }
                }
                Button("重命名…", action: onRename)
                Divider()
                Button("取消并移除", role: .destructive) {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.cancelPendingPinnedChat(id: pinned.id)
                    }
                }
            } else {
                Button("打开对话", action: onOpen)
                if !availableSlots.isEmpty {
                    Menu("绑定到快捷键槽位") {
                        ForEach(availableSlots) { slot in
                            let currentTitle = store.pinnedChat(for: slot)?.title
                            let label = currentTitle.map { "\(slot.binding.displayString)（当前：\($0)）" }
                                ?? "\(slot.binding.displayString)（空）"
                            Button(label) {
                                onBindToSlot(slot.id)
                            }
                        }
                    }
                }
                Button("原地替换链接 / ID…", action: onReplaceID)
                Button("重命名…", action: onRename)
                Button("复制网页链接", action: onCopyURL)
                Divider()
                Button("移除", role: .destructive, action: onRemove)
            }
        }
    }
}

// MARK: - Wide Two-Column Project Card

private struct ProjectCardView: View {
    let project: Project
    let allProjects: [Project]
    let store: WorkspaceStore
    @Binding var draggingProjectId: UUID?
    let onNewTask: () -> Void
    let onRenameProject: () -> Void
    let onImportChat: () -> Void
    let onRebindChat: (ProjectChat) -> Void
    let onRenameChat: (ProjectChat) -> Void
    let onCopyWebURL: (String) -> Void

    @State private var isDropTargeted = false
    @State private var isRemovedExpanded = false
    private let maxSectionHeight: CGFloat = 176

    private var canStart: Bool {
        store.canStartNewTask(in: project)
    }

    private var visibleChats: [ProjectChat] {
        project.chats
            .filter { $0.status != .deletedInGemini }
            .sorted { $0.sortTimestamp > $1.sortTimestamp }
    }

    private var deletedInProject: [ProjectChat] {
        project.chats.filter { $0.status == .deletedInGemini }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow

            if project.isExpanded {
                HStack(alignment: .top, spacing: 0) {
                    ViewThatFits(in: .vertical) {
                        leftTasksColumn
                        ScrollView(.vertical, showsIndicators: true) {
                            leftTasksColumn
                                .padding(.trailing, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: maxSectionHeight, alignment: .topLeading)
                    .padding(.trailing, 10)

                    ViewThatFits(in: .vertical) {
                        rightFoldersColumn
                        ScrollView(.vertical, showsIndicators: true) {
                            rightFoldersColumn
                                .padding(.trailing, 4)
                        }
                    }
                    .frame(width: 148, alignment: .topLeading)
                    .frame(maxHeight: maxSectionHeight, alignment: .top)
                    .padding(.leading, 10)
                }
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(CastorTheme.border)
                        .frame(width: 1)
                        .padding(.trailing, 158)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(CastorTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    isDropTargeted ? CastorTheme.accent : CastorTheme.border,
                    lineWidth: isDropTargeted ? 1.5 : 1
                )
        )
        .opacity(project.tier == .archived && !project.isExpanded ? 0.76 : 1.0)
        .onDrop(
            of: [.fileURL, .utf8PlainText, .plainText],
            delegate: ProjectCardDropDelegate(
                targetProjectId: project.id,
                draggingProjectId: $draggingProjectId,
                isFileDropTargeted: $isDropTargeted,
                store: store
            )
        )
        .contextMenu {
            projectContextMenu
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: project.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(CastorTheme.textSecondary)
                    .frame(width: 11)
                if project.tier == .pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(CastorTheme.accent)
                }
                Text(project.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(CastorTheme.textPrimary)
                    .lineLimit(1)

                if project.tier == .archived {
                    Text("归档")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(CastorTheme.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(CastorTheme.surfaceElevated, in: Capsule())
                } else if !visibleChats.isEmpty {
                    Text("\(visibleChats.count)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(CastorTheme.textTertiary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                store.toggleProjectExpanded(id: project.id)
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Button {
                    onNewTask()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("任务")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(canStart ? CastorTheme.accent : CastorTheme.textTertiary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        canStart ? CastorTheme.accentSurface : CastorTheme.surfaceElevated.opacity(0.6),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                .help(canStart ? "在 Gemini 中新建带本项目文件夹的任务对话" : "请先点击 + 目录绑定至少一个有效文件夹")

                Button {
                    pickFolders()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("目录")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(canStart ? CastorTheme.textSecondary : CastorTheme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        canStart ? CastorTheme.surfaceElevated : CastorTheme.accentSurface,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help("添加或从 Finder 拖拽文件夹到此项目")
            }
        }
        .onDrag {
            draggingProjectId = project.id
            return NSItemProvider(object: "castor-project:\(project.id.uuidString)" as NSString)
        }
    }

    // MARK: - Left Column: Tasks + Removed Drawer

    private var leftTasksColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            if visibleChats.isEmpty {
                Text(canStart ? "暂无任务" : "等待绑定文件夹")
                    .font(.system(size: 12))
                    .foregroundStyle(CastorTheme.textTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            } else {
                ForEach(visibleChats) { chat in
                    chatRow(chat)
                }
            }

            if !deletedInProject.isEmpty {
                removedDrawer
            }
        }
    }

    // MARK: - Right Column: Bound Folders

    private var rightFoldersColumn: some View {
        VStack(alignment: .leading, spacing: 5) {
            if project.folderPaths.isEmpty {
                Text("尚未绑定目录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CastorTheme.textTertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
            } else {
                ForEach(project.folderPaths, id: \.self) { path in
                    FolderChipView(
                        path: path,
                        valid: store.isFolderValid(path),
                        onRemove: { store.removeFolder(path, from: project.id) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func chatRow(_ chat: ProjectChat) -> some View {
        if chat.status == .pending {
            let capturing = store.isActivelyCapturing(chatId: chat.id)
            HStack(spacing: 6) {
                if capturing {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: "clock")
                        .font(.system(size: 11))
                        .foregroundStyle(CastorTheme.warning)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CastorTheme.textPrimary)
                        .lineLimit(1)
                    Text(capturing ? "等待发送首条消息…" : "未自动绑定")
                        .font(.system(size: 10.5))
                        .foregroundStyle(CastorTheme.textSecondary)
                }

                Spacer()

                Button {
                    store.cancelPendingTask(projectId: project.id, chatId: chat.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(CastorTheme.textSecondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("取消并移除占位")
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(CastorTheme.accentSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .contextMenu {
                Button("手动绑定链接 / ID…") { onRebindChat(chat) }
                Button("重命名…") { onRenameChat(chat) }
                Divider()
                Button("取消并移除", role: .destructive) {
                    store.cancelPendingTask(projectId: project.id, chatId: chat.id)
                }
            }
        } else {
            ActiveTaskRowView(
                chat: chat,
                projectId: project.id,
                otherProjects: allProjects.filter { $0.id != project.id },
                onOpen: { store.openProjectChat(chat) },
                onRename: { onRenameChat(chat) },
                onRebind: { onRebindChat(chat) },
                onMove: { targetId in
                    store.moveProjectChat(chatId: chat.id, from: project.id, to: targetId)
                },
                onCopyURL: {
                    if let cid = chat.conversationId {
                        onCopyWebURL(cid)
                    }
                },
                onRemove: { store.removeProjectChat(projectId: project.id, chatId: chat.id) }
            )
        }
    }

    // MARK: - Per-Project Removed Drawer

    private var removedDrawer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle()
                .fill(CastorTheme.border)
                .frame(height: 1)
                .padding(.top, 4)

            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isRemovedExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isRemovedExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                        Text("已移除 · \(deletedInProject.count)")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(CastorTheme.textTertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if isRemovedExpanded {
                    Button("清空") {
                        store.clearDeletedChats(in: project.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5))
                    .foregroundStyle(CastorTheme.textSecondary)
                }
            }
            .padding(.horizontal, 4)

            if isRemovedExpanded {
                VStack(spacing: 2) {
                    ForEach(deletedInProject) { chat in
                        RemovedTaskRowView(
                            chat: chat,
                            onTryOpen: { store.openProjectChat(chat) },
                            onDeletePermanently: {
                                store.permanentlyDeleteChat(projectId: project.id, chatId: chat.id)
                            }
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var projectContextMenu: some View {
        Button("新建任务…") { onNewTask() }
            .disabled(!canStart)
        Button("添加绑定目录…") { pickFolders() }
        Button("将本项目目录追加到当前 Gemini 对话") {
            Task {
                await store.appendProjectFoldersToCurrentChat(projectId: project.id)
            }
        }
        .disabled(!canStart)
        Button("手动粘贴链接导入已有对话…") { onImportChat() }
        Divider()
        if project.tier == .pinned {
            Button("取消置顶") { store.setProjectTier(id: project.id, tier: .normal) }
        } else {
            Button("置顶项目") { store.setProjectTier(id: project.id, tier: .pinned) }
        }
        if project.tier == .archived {
            Button("取消置底（恢复常规）") { store.setProjectTier(id: project.id, tier: .normal) }
        } else {
            Button("置底归档") { store.setProjectTier(id: project.id, tier: .archived) }
        }
        Button("上移") { store.moveProject(id: project.id, direction: .up) }
            .disabled(!store.canMoveProject(id: project.id, direction: .up))
        Button("下移") { store.moveProject(id: project.id, direction: .down) }
            .disabled(!store.canMoveProject(id: project.id, direction: .down))
        Divider()
        Button("重命名项目…") { onRenameProject() }
        Button("删除项目", role: .destructive) {
            store.deleteProject(id: project.id)
        }
    }

    private func pickFolders() {
        let panel = NSOpenPanel()
        panel.title = "选择要绑定到「\(project.name)」的文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            store.addFolders(panel.urls.map(\.path), to: project.id)
        }
    }
}

private struct ProjectCardDropDelegate: DropDelegate {
    let targetProjectId: UUID
    @Binding var draggingProjectId: UUID?
    @Binding var isFileDropTargeted: Bool
    let store: WorkspaceStore

    private func isProjectDrag(_ info: DropInfo) -> Bool {
        draggingProjectId != nil
            && info.hasItemsConforming(to: [.utf8PlainText, .plainText])
            && !info.hasItemsConforming(to: [.fileURL])
    }

    func validateDrop(info: DropInfo) -> Bool {
        isProjectDrag(info) || info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        if isProjectDrag(info), let dragged = draggingProjectId, dragged != targetProjectId {
            withAnimation(.easeInOut(duration: 0.16)) {
                store.reorderProject(draggedId: dragged, onto: targetProjectId)
            }
        } else if info.hasItemsConforming(to: [.fileURL]) {
            isFileDropTargeted = true
        }
    }

    func dropExited(info: DropInfo) {
        isFileDropTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if isProjectDrag(info) {
            return DropProposal(operation: .move)
        }
        return DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        isFileDropTargeted = false
        if isProjectDrag(info), let dragged = draggingProjectId {
            if dragged != targetProjectId {
                withAnimation(.easeInOut(duration: 0.16)) {
                    store.reorderProject(draggedId: dragged, onto: targetProjectId)
                }
            }
            draggingProjectId = nil
            return true
        }

        draggingProjectId = nil
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }

        let projectId = targetProjectId
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let direct = item as? URL {
                    url = direct
                } else {
                    url = nil
                }
                guard let url else { return }
                Task { @MainActor in
                    store.addFolders([url.path], to: projectId)
                }
            }
        }
        return true
    }
}

// MARK: - Subcomponents

private struct FolderChipView: View {
    let path: String
    let valid: Bool
    let onRemove: () -> Void

    @State private var isHovered = false

    private var folderName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: valid ? "folder.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(valid ? CastorTheme.textSecondary : CastorTheme.danger)
            Text(folderName)
                .font(.system(size: 11.5))
                .foregroundStyle(valid ? CastorTheme.textPrimary : CastorTheme.danger)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 2)

            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(CastorTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            valid ? CastorTheme.surfaceElevated : CastorTheme.dangerSurface,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .help(valid ? path : "目录不存在或已移动，发起任务时将自动跳过：\n\(path)")
    }
}

private struct ActiveTaskRowView: View {
    let chat: ProjectChat
    let projectId: UUID
    let otherProjects: [Project]
    let onOpen: () -> Void
    let onRename: () -> Void
    let onRebind: () -> Void
    let onMove: (UUID) -> Void
    let onCopyURL: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 7) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 11))
                    .foregroundStyle(CastorTheme.textSecondary)
                Text(chat.title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(CastorTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .padding(.horizontal, 7)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
            .background(
                isHovered ? CastorTheme.surfaceHover : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("打开对话", action: onOpen)
            Button("重命名…", action: onRename)
            Button("手动替换 / 重新绑定 ID…", action: onRebind)

            if !otherProjects.isEmpty {
                Menu("移动至其他项目") {
                    ForEach(otherProjects) { target in
                        Button(target.name) {
                            onMove(target.id)
                        }
                    }
                }
            }

            if chat.conversationId != nil {
                Button("复制网页链接", action: onCopyURL)
            }
            Divider()
            Button("从 Castor 移除", role: .destructive, action: onRemove)
        }
    }
}

private struct RemovedTaskRowView: View {
    let chat: ProjectChat
    let onTryOpen: () -> Void
    let onDeletePermanently: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onTryOpen) {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10))
                        .foregroundStyle(CastorTheme.textTertiary)
                    Text(chat.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(CastorTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击尝试在 Gemini 中打开；若仅因缓存淘汰未删除，打开后将自动恢复")

            Button(role: .destructive, action: onDeletePermanently) {
                Image(systemName: "trash")
                    .font(.system(size: 10))
                    .foregroundStyle(isHovered ? CastorTheme.danger : CastorTheme.textTertiary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("从历史中彻底移除")
        }
        .padding(.horizontal, 7)
        .frame(minHeight: 26)
        .background(
            isHovered ? CastorTheme.surfaceHover.opacity(0.6) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7)
        )
        .onHover { isHovered = $0 }
    }
}
