import Foundation
import Observation

public enum ImportError: Error, LocalizedError, Equatable, Sendable {
    case invalidInput
    case duplicateInProject
    case duplicateInPinned
    case targetNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidInput:
            return "无法从输入中识别有效的 Gemini 对话链接或 ID"
        case .duplicateInProject:
            return "该项目中已存在相同的对话 ID"
        case .duplicateInPinned:
            return "置顶常用对话中已存在相同的对话 ID"
        case .targetNotFound:
            return "找不到目标项目或对话"
        }
    }
}

@MainActor
@Observable
public final class WorkspaceStore {
    public private(set) var data: WorkspaceData
    public private(set) var databaseStatus: DatabaseConnectionStatus = .notFound
    public private(set) var activeCapture: PendingCapture?
    public private(set) var missingPinnedChatIDs: Set<UUID> = []
    public private(set) var failedHotkeys: Set<HotkeyAction> = []
    public private(set) var toastMessage: String?
    public private(set) var lastKnownCacheIDs: Set<String> = []
    public private(set) var resolvedDatabaseURL: URL?

    public let storageURL: URL

    @ObservationIgnored private let reader: any ConversationDatabaseReading
    @ObservationIgnored private let launcher: any GeminiLaunching
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private var watcher: CacheSyncWatcher?
    @ObservationIgnored private var captureTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?

    @ObservationIgnored public var onAlwaysOnTopChanged: (@MainActor (Bool) -> Void)?
    @ObservationIgnored public var onHotkeysChanged: (@MainActor () -> Void)?
    @ObservationIgnored public var onAutoCollapseSettingsChanged: (@MainActor () -> Void)?
    @ObservationIgnored public var onAppearanceChanged: (@MainActor (AppearanceMode) -> Void)?
    @ObservationIgnored public var onHideDockIconChanged: (@MainActor (Bool) -> Void)?
    @ObservationIgnored public var onOrbConfigChanged: (@MainActor () -> Void)?

    public static func defaultStorageURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Castor", isDirectory: true)
            .appendingPathComponent("data.json", isDirectory: false)
    }

    public init(
        storageURL: URL? = nil,
        reader: any ConversationDatabaseReading = SQLiteConversationReader(),
        launcher: any GeminiLaunching? = nil,
        fileManager: FileManager = .default,
        enableWatcher: Bool = true
    ) {
        self.fileManager = fileManager
        self.storageURL = storageURL ?? Self.defaultStorageURL(fileManager: fileManager)
        self.reader = reader
        self.launcher = launcher ?? GeminiLauncherService(fileManager: fileManager)
        self.data = Self.loadData(from: self.storageURL, fileManager: fileManager)

        if self.data.settings.pinnedHotkeySlots.isEmpty {
            var migratedSlots: [HotkeySlot] = []
            for idx in self.data.pinnedChats.indices {
                if let legacyHotkey = self.data.pinnedChats[idx].hotkey {
                    migratedSlots.append(HotkeySlot(binding: legacyHotkey, pinnedChatId: self.data.pinnedChats[idx].id))
                    self.data.pinnedChats[idx].hotkey = nil
                }
            }
            if !migratedSlots.isEmpty {
                self.data.settings.pinnedHotkeySlots = migratedSlots
                self.data.settings.pinnedHotkeysEnabled = true
                self.save()
            }
        }

        if enableWatcher {
            let watcher = CacheSyncWatcher { [weak self] in
                self?.syncWithDatabaseNow()
            }
            self.watcher = watcher
        }
    }

    // MARK: - Lifecycle

    public func startMonitoring() {
        syncWithDatabaseNow()
    }

    public func stopMonitoring() {
        captureTimeoutTask?.cancel()
        captureTimeoutTask = nil
        watcher?.stop()
    }

    // MARK: - Projects

    public enum MoveDirection: Sendable {
        case up
        case down
    }

    public var orderedProjects: [Project] {
        let pinned = data.projects.filter { $0.tier == .pinned }
        let normal = data.projects.filter { $0.tier == .normal }
        let archived = data.projects.filter { $0.tier == .archived }
        return pinned + normal + archived
    }

    @discardableResult
    public func addProject(name: String, folderPaths: [String] = []) -> Project {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "未命名项目" : trimmed
        let dedupedFolders = deduplicatePaths(folderPaths)
        let project = Project(name: finalName, folderPaths: dedupedFolders, isExpanded: true, tier: .normal, chats: [])
        data.projects.append(project)
        normalizeProjectOrder()
        save()
        return project
    }

    public func setProjectTier(id: UUID, tier: ProjectTier) {
        guard let idx = data.projects.firstIndex(where: { $0.id == id }) else { return }
        var project = data.projects.remove(at: idx)
        let previousTier = project.tier
        project.tier = tier
        if tier == .archived {
            project.isExpanded = false
        } else if previousTier == .archived {
            project.isExpanded = true
        }
        data.projects.insert(project, at: 0)
        normalizeProjectOrder()
        save()
    }

    public func canMoveProject(id: UUID, direction: MoveDirection) -> Bool {
        let ordered = orderedProjects
        guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return false }
        let targetIdx = direction == .up ? idx - 1 : idx + 1
        guard targetIdx >= 0, targetIdx < ordered.count else { return false }
        return ordered[targetIdx].tier == ordered[idx].tier
    }

    public func moveProject(id: UUID, direction: MoveDirection) {
        normalizeProjectOrder()
        guard let idx = data.projects.firstIndex(where: { $0.id == id }) else { return }
        let targetIdx = direction == .up ? idx - 1 : idx + 1
        guard targetIdx >= 0, targetIdx < data.projects.count,
              data.projects[targetIdx].tier == data.projects[idx].tier else {
            return
        }
        data.projects.swapAt(idx, targetIdx)
        save()
    }

    public func reorderProject(draggedId: UUID, onto targetId: UUID) {
        guard draggedId != targetId else { return }
        normalizeProjectOrder()
        guard let srcIdx = data.projects.firstIndex(where: { $0.id == draggedId }),
              let dstIdx = data.projects.firstIndex(where: { $0.id == targetId }) else {
            return
        }
        let targetTier = data.projects[dstIdx].tier
        var moved = data.projects.remove(at: srcIdx)
        let previousTier = moved.tier
        moved.tier = targetTier
        if targetTier == .archived {
            moved.isExpanded = false
        } else if previousTier == .archived {
            moved.isExpanded = true
        }

        if let newDstIdx = data.projects.firstIndex(where: { $0.id == targetId }) {
            let insertIdx = srcIdx < dstIdx ? min(newDstIdx + 1, data.projects.count) : newDstIdx
            data.projects.insert(moved, at: insertIdx)
        } else {
            data.projects.append(moved)
        }
        normalizeProjectOrder()
        save()
    }

    private func normalizeProjectOrder() {
        let ordered = orderedProjects
        if data.projects != ordered {
            data.projects = ordered
        }
    }

    public func renameProject(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = data.projects.firstIndex(where: { $0.id == id }) else { return }
        data.projects[idx].name = trimmed
        save()
    }

    public func deleteProject(id: UUID) {
        if activeCapture?.projectId == id {
            clearActiveCapture()
        }
        data.projects.removeAll { $0.id == id }
        save()
    }

    public func toggleProjectExpanded(id: UUID) {
        guard let idx = data.projects.firstIndex(where: { $0.id == id }) else { return }
        data.projects[idx].isExpanded.toggle()
        save()
    }

    public func addFolders(_ paths: [String], to projectId: UUID) {
        guard let idx = data.projects.firstIndex(where: { $0.id == projectId }) else { return }
        let existing = Set(data.projects[idx].folderPaths)
        var added = 0
        for rawPath in paths {
            let standardized = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if !existing.contains(standardized) && !data.projects[idx].folderPaths.contains(standardized) {
                data.projects[idx].folderPaths.append(standardized)
                added += 1
            }
        }
        if added > 0 {
            save()
            showToast("已绑定 \(added) 个文件夹")
        }
    }

    public func removeFolder(_ path: String, from projectId: UUID) {
        guard let idx = data.projects.firstIndex(where: { $0.id == projectId }) else { return }
        data.projects[idx].folderPaths.removeAll { $0 == path }
        save()
    }

    public func isFolderValid(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    public func validFolderPaths(for project: Project) -> [String] {
        project.folderPaths.filter { isFolderValid($0) }
    }

    public func canStartNewTask(in project: Project) -> Bool {
        !validFolderPaths(for: project).isEmpty
    }

    // MARK: - Standalone Gemini Launchers

    public func openNewChat() async {
        if !launcher.isGeminiRunning {
            showToast("正在启动 Gemini.app…")
        }
        let result = await launcher.openNewChat()
        if !result.launched {
            showToast(result.errorMessage ?? "无法打开 Gemini 新对话")
        }
    }

    public func openNewTemporaryChat() async {
        if !launcher.isGeminiRunning {
            showToast("正在启动 Gemini.app…")
        }
        let result = await launcher.openNewTemporaryChat()
        if !result.launched {
            showToast(result.errorMessage ?? "无法打开 Gemini 临时对话")
        }
    }

    // MARK: - Tasks & Capture

    @discardableResult
    public func startNewTask(in projectId: UUID, title: String) async -> ProjectChat? {
        guard let idx = data.projects.firstIndex(where: { $0.id == projectId }) else { return nil }
        guard !validFolderPaths(for: data.projects[idx]).isEmpty else {
            showToast("请先为该项目绑定至少一个有效文件夹")
            return nil
        }

        // Single active capture rule: cancel any previous active capture listener.
        if activeCapture != nil {
            clearActiveCapture()
        }

        let baselineResult = readBaselineIDs()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmedTitle.isEmpty ? Self.defaultTaskTitle() : trimmedTitle

        let now = Date()
        let pendingChat = ProjectChat(
            title: finalTitle,
            conversationId: nil,
            status: .pending,
            seenInCache: false,
            createdAt: now,
            lastOpenedAt: now
        )

        data.projects[idx].isExpanded = true
        data.projects[idx].chats.insert(pendingChat, at: 0)
        sortChatsInProject(at: idx)
        data.settings.lastSelectedProjectId = projectId
        save()

        let capture = PendingCapture(
            projectId: projectId,
            chatId: pendingChat.id,
            baselineIDs: baselineResult.ids,
            startedAt: Date()
        )
        activeCapture = capture
        watcher?.setCaptureMode(true)
        scheduleCaptureTimeout(for: pendingChat.id)

        if !launcher.isGeminiRunning {
            showToast("正在启动 Gemini.app…")
        }

        let launchResult = await launcher.openNewTask(
            folderPaths: data.projects[idx].folderPaths,
            delayMs: data.settings.newChatDelayMs
        )

        if !launchResult.launched {
            showToast(launchResult.errorMessage ?? "无法拉起 Gemini.app")
        } else if let err = launchResult.errorMessage {
            showToast(err)
        } else if !launchResult.skippedFolders.isEmpty {
            showToast("已发起任务，跳过 \(launchResult.skippedFolders.count) 个失效目录")
        } else if !baselineResult.available {
            showToast("未检测到缓存库，已发起任务（可稍后右键手动绑定）")
        }

        return pendingChat
    }

    public func cancelPendingTask(projectId: UUID, chatId: UUID) {
        if activeCapture?.chatId == chatId {
            clearActiveCapture()
        }
        guard let pIdx = data.projects.firstIndex(where: { $0.id == projectId }) else { return }
        data.projects[pIdx].chats.removeAll { $0.id == chatId && $0.status == .pending }
        save()
    }

    public func isActivelyCapturing(chatId: UUID) -> Bool {
        activeCapture?.chatId == chatId
    }

    public func openProjectChat(_ chat: ProjectChat) {
        guard let conversationId = chat.conversationId else {
            showToast("该任务尚未绑定对话 ID")
            return
        }
        guard launcher.openConversation(id: conversationId) else {
            showToast("打开对话失败: \(conversationId)")
            return
        }

        if chat.status == .active {
            for pIdx in data.projects.indices {
                if let cIdx = data.projects[pIdx].chats.firstIndex(where: { $0.id == chat.id }) {
                    data.projects[pIdx].chats[cIdx].lastOpenedAt = Date()
                    sortChatsInProject(at: pIdx)
                    save()
                    break
                }
            }
        }
    }

    public func openPinnedChat(_ chat: PinnedChat) {
        if chat.isPending {
            showToast("该常用对话尚未绑定 ID，请先在 Gemini 发送首条消息或右键手动绑定")
            return
        }
        guard launcher.openConversation(id: chat.conversationId) else {
            showToast("打开常用对话失败: \(chat.conversationId)")
            return
        }
        if let idx = data.pinnedChats.firstIndex(where: { $0.id == chat.id }) {
            data.pinnedChats[idx].lastOpenedAt = Date()
            save()
        }
    }

    @discardableResult
    public func startNewPinnedChat(title: String) async -> PinnedChat {
        if activeCapture != nil {
            clearActiveCapture()
        }

        let baselineResult = readBaselineIDs()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmedTitle.isEmpty ? "常用对话 \(Self.defaultTimestampSuffix())" : trimmedTitle

        let now = Date()
        let pending = PinnedChat(
            title: finalTitle,
            conversationId: "",
            status: .pending,
            seenInCache: false,
            createdAt: now,
            lastOpenedAt: now
        )
        data.pinnedChats.append(pending)
        save()

        let capture = PendingCapture(
            projectId: nil,
            chatId: pending.id,
            baselineIDs: baselineResult.ids,
            startedAt: now
        )
        activeCapture = capture
        watcher?.setCaptureMode(true)
        scheduleCaptureTimeout(for: pending.id)

        if !launcher.isGeminiRunning {
            showToast("正在启动 Gemini.app…")
        }

        let launchResult = await launcher.openNewChat()
        if !launchResult.launched {
            showToast(launchResult.errorMessage ?? "无法拉起 Gemini.app")
        } else if !baselineResult.available {
            showToast("未检测到缓存库，已发起常用对话（可稍后右键手动绑定）")
        }

        return pending
    }

    public func cancelPendingPinnedChat(id: UUID) {
        if activeCapture?.chatId == id {
            clearActiveCapture()
        }
        data.pinnedChats.removeAll { $0.id == id && $0.isPending }
        for idx in data.settings.pinnedHotkeySlots.indices where data.settings.pinnedHotkeySlots[idx].pinnedChatId == id {
            data.settings.pinnedHotkeySlots[idx].pinnedChatId = nil
        }
        missingPinnedChatIDs.remove(id)
        save()
    }

    public func appendProjectFoldersToCurrentChat(projectId: UUID) async {
        guard let project = data.projects.first(where: { $0.id == projectId }) else { return }
        if !launcher.isGeminiRunning {
            showToast("正在启动 Gemini.app…")
        }
        let result = await launcher.appendFoldersToCurrentChat(folderPaths: project.folderPaths)
        if !result.launched {
            showToast(result.errorMessage ?? "追加目录失败")
        } else if !result.skippedFolders.isEmpty {
            showToast("已追加 \(result.attachedFolders.count) 个目录，跳过 \(result.skippedFolders.count) 个失效目录")
        } else {
            showToast("已向当前 Gemini 对话追加 \(result.attachedFolders.count) 个目录")
        }
    }

    public func renameProjectChat(projectId: UUID, chatId: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let pIdx = data.projects.firstIndex(where: { $0.id == projectId }),
              let cIdx = data.projects[pIdx].chats.firstIndex(where: { $0.id == chatId }) else {
            return
        }
        data.projects[pIdx].chats[cIdx].title = trimmed
        save()
    }

    public func moveProjectChat(chatId: UUID, from sourceProjectId: UUID, to targetProjectId: UUID) {
        guard sourceProjectId != targetProjectId,
              let srcIdx = data.projects.firstIndex(where: { $0.id == sourceProjectId }),
              let dstIdx = data.projects.firstIndex(where: { $0.id == targetProjectId }),
              let cIdx = data.projects[srcIdx].chats.firstIndex(where: { $0.id == chatId }) else {
            return
        }

        let chat = data.projects[srcIdx].chats[cIdx]
        if let cid = chat.conversationId,
           data.projects[dstIdx].chats.contains(where: { $0.conversationId == cid }) {
            showToast("目标项目中已存在相同对话 ID")
            return
        }

        if activeCapture?.chatId == chatId {
            activeCapture?.projectId = targetProjectId
        }
        data.projects[srcIdx].chats.remove(at: cIdx)
        data.projects[dstIdx].chats.insert(chat, at: 0)
        sortChatsInProject(at: dstIdx)
        data.projects[dstIdx].isExpanded = true
        save()
    }

    public func removeProjectChat(projectId: UUID, chatId: UUID) {
        if activeCapture?.chatId == chatId {
            clearActiveCapture()
        }
        guard let pIdx = data.projects.firstIndex(where: { $0.id == projectId }) else { return }
        data.projects[pIdx].chats.removeAll { $0.id == chatId }
        save()
    }

    @discardableResult
    public func rebindProjectChat(projectId: UUID, chatId: UUID, rawInput: String) -> Result<Void, ImportError> {
        guard let extractedId = URLParser.extractConversationId(from: rawInput) else {
            return .failure(.invalidInput)
        }
        guard let pIdx = data.projects.firstIndex(where: { $0.id == projectId }),
              let cIdx = data.projects[pIdx].chats.firstIndex(where: { $0.id == chatId }) else {
            return .failure(.targetNotFound)
        }

        let duplicate = data.projects[pIdx].chats.contains {
            $0.id != chatId && $0.conversationId == extractedId
        }
        if duplicate {
            return .failure(.duplicateInProject)
        }

        if activeCapture?.chatId == chatId {
            clearActiveCapture()
        }

        data.projects[pIdx].chats[cIdx].conversationId = extractedId
        data.projects[pIdx].chats[cIdx].status = .active
        data.projects[pIdx].chats[cIdx].seenInCache = lastKnownCacheIDs.contains(extractedId)
        save()
        return .success(())
    }

    // MARK: - Import & Pinned Chats

    @discardableResult
    public func importChatToProject(
        projectId: UUID,
        rawInput: String,
        title: String?
    ) -> Result<ProjectChat, ImportError> {
        guard let extractedId = URLParser.extractConversationId(from: rawInput) else {
            return .failure(.invalidInput)
        }
        guard let pIdx = data.projects.firstIndex(where: { $0.id == projectId }) else {
            return .failure(.targetNotFound)
        }
        if data.projects[pIdx].chats.contains(where: { $0.conversationId == extractedId }) {
            return .failure(.duplicateInProject)
        }

        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let finalTitle = trimmedTitle.isEmpty ? "导入任务 \(extractedId.prefix(6))" : trimmedTitle

        let chat = ProjectChat(
            title: finalTitle,
            conversationId: extractedId,
            status: .active,
            seenInCache: lastKnownCacheIDs.contains(extractedId),
            createdAt: Date()
        )
        data.projects[pIdx].isExpanded = true
        data.projects[pIdx].chats.insert(chat, at: 0)
        sortChatsInProject(at: pIdx)
        save()
        return .success(chat)
    }

    private func sortChatsInProject(at index: Int) {
        data.projects[index].chats.sort { $0.sortTimestamp > $1.sortTimestamp }
    }

    @discardableResult
    public func addPinnedChat(
        title: String,
        rawInput: String,
        hotkey: HotkeyBinding? = nil
    ) -> Result<PinnedChat, ImportError> {
        guard let extractedId = URLParser.extractConversationId(from: rawInput) else {
            return .failure(.invalidInput)
        }
        if data.pinnedChats.contains(where: { $0.conversationId == extractedId }) {
            return .failure(.duplicateInPinned)
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmedTitle.isEmpty ? "常用对话 \(extractedId.prefix(6))" : trimmedTitle

        let pinned = PinnedChat(
            title: finalTitle,
            conversationId: extractedId,
            hotkey: hotkey,
            seenInCache: lastKnownCacheIDs.contains(extractedId),
            createdAt: Date()
        )
        data.pinnedChats.append(pinned)
        save()
        if hotkey != nil {
            onHotkeysChanged?()
        }
        return .success(pinned)
    }

    @discardableResult
    public func replacePinnedChatID(id: UUID, rawInput: String) -> Result<Void, ImportError> {
        guard let extractedId = URLParser.extractConversationId(from: rawInput) else {
            return .failure(.invalidInput)
        }
        guard let idx = data.pinnedChats.firstIndex(where: { $0.id == id }) else {
            return .failure(.targetNotFound)
        }
        if data.pinnedChats.contains(where: { $0.id != id && $0.conversationId == extractedId }) {
            return .failure(.duplicateInPinned)
        }

        if activeCapture?.chatId == id {
            clearActiveCapture()
        }

        data.pinnedChats[idx].conversationId = extractedId
        data.pinnedChats[idx].status = .active
        data.pinnedChats[idx].seenInCache = lastKnownCacheIDs.contains(extractedId)
        missingPinnedChatIDs.remove(id)
        save()
        return .success(())
    }

    public func renamePinnedChat(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = data.pinnedChats.firstIndex(where: { $0.id == id }) else { return }
        data.pinnedChats[idx].title = trimmed
        save()
    }

    public func removePinnedChat(id: UUID) {
        if activeCapture?.chatId == id {
            clearActiveCapture()
        }
        data.pinnedChats.removeAll { $0.id == id }
        missingPinnedChatIDs.remove(id)
        for idx in data.settings.pinnedHotkeySlots.indices where data.settings.pinnedHotkeySlots[idx].pinnedChatId == id {
            data.settings.pinnedHotkeySlots[idx].pinnedChatId = nil
        }
        save()
    }

    // MARK: - Pinned Hotkey Slots

    public var visibleHotkeySlots: [HotkeySlot] {
        guard data.settings.pinnedHotkeysEnabled,
              !data.pinnedChats.isEmpty,
              !data.settings.pinnedHotkeySlots.isEmpty else {
            return []
        }
        let limit = min(data.pinnedChats.count, data.settings.pinnedHotkeySlots.count)
        return Array(data.settings.pinnedHotkeySlots.prefix(limit))
    }

    public func pinnedChat(for slot: HotkeySlot) -> PinnedChat? {
        guard let pid = slot.pinnedChatId else { return nil }
        return data.pinnedChats.first { $0.id == pid }
    }

    public var unboundPinnedChats: [PinnedChat] {
        let boundIDs = Set(visibleHotkeySlots.compactMap(\.pinnedChatId))
        return data.pinnedChats
            .filter { !boundIDs.contains($0.id) }
            .sorted { $0.sortTimestamp > $1.sortTimestamp }
    }

    public func setPinnedHotkeysEnabled(_ enabled: Bool) {
        guard data.settings.pinnedHotkeysEnabled != enabled else { return }
        data.settings.pinnedHotkeysEnabled = enabled
        if enabled && data.settings.pinnedHotkeySlots.isEmpty {
            data.settings.pinnedHotkeySlots = [
                HotkeySlot(binding: HotkeyBinding(keyCode: 18, modifiers: 6144)),
                HotkeySlot(binding: HotkeyBinding(keyCode: 19, modifiers: 6144)),
                HotkeySlot(binding: HotkeyBinding(keyCode: 20, modifiers: 6144))
            ]
        }
        save()
        onHotkeysChanged?()
    }

    @discardableResult
    public func addHotkeySlot(binding: HotkeyBinding? = nil) -> HotkeySlot {
        let resolvedBinding: HotkeyBinding
        if let binding {
            resolvedBinding = binding
        } else {
            let existing = Set(data.settings.pinnedHotkeySlots.map(\.binding))
            let defaultKeyCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25] // 1..9
            let candidates = defaultKeyCodes.map { HotkeyBinding(keyCode: $0, modifiers: 6144) }
            resolvedBinding = candidates.first(where: { !existing.contains($0) })
                ?? HotkeyBinding(keyCode: 18, modifiers: 6144)
        }
        let slot = HotkeySlot(binding: resolvedBinding)
        data.settings.pinnedHotkeySlots.append(slot)
        save()
        onHotkeysChanged?()
        return slot
    }

    public func updateHotkeySlot(id: UUID, binding: HotkeyBinding) {
        guard let idx = data.settings.pinnedHotkeySlots.firstIndex(where: { $0.id == id }) else { return }
        data.settings.pinnedHotkeySlots[idx].binding = binding
        save()
        onHotkeysChanged?()
    }

    public func removeHotkeySlot(id: UUID) {
        data.settings.pinnedHotkeySlots.removeAll { $0.id == id }
        save()
        onHotkeysChanged?()
    }

    public func bindPinnedChat(_ pinnedChatId: UUID, toSlot slotId: UUID) {
        guard data.pinnedChats.contains(where: { $0.id == pinnedChatId }),
              let targetIdx = data.settings.pinnedHotkeySlots.firstIndex(where: { $0.id == slotId }) else {
            return
        }

        if let sourceIdx = data.settings.pinnedHotkeySlots.firstIndex(where: { $0.pinnedChatId == pinnedChatId }) {
            guard sourceIdx != targetIdx else { return }
            let displacedChatId = data.settings.pinnedHotkeySlots[targetIdx].pinnedChatId
            data.settings.pinnedHotkeySlots[targetIdx].pinnedChatId = pinnedChatId
            data.settings.pinnedHotkeySlots[sourceIdx].pinnedChatId = displacedChatId
        } else {
            data.settings.pinnedHotkeySlots[targetIdx].pinnedChatId = pinnedChatId
        }

        save()
    }

    public func unbindHotkeySlot(id: UUID) {
        guard let idx = data.settings.pinnedHotkeySlots.firstIndex(where: { $0.id == id }) else { return }
        data.settings.pinnedHotkeySlots[idx].pinnedChatId = nil
        save()
    }

    public func openHotkeySlot(id: UUID) {
        guard let slot = data.settings.pinnedHotkeySlots.first(where: { $0.id == id }) else { return }
        if let chat = pinnedChat(for: slot) {
            openPinnedChat(chat)
        } else {
            showToast("该快捷键槽位尚未绑定常用对话")
        }
    }

    // MARK: - Deleted Chats Section

    public var deletedChats: [(project: Project, chat: ProjectChat)] {
        data.projects.flatMap { project in
            project.chats
                .filter { $0.status == .deletedInGemini }
                .map { (project: project, chat: $0) }
        }
    }

    public func deletedChats(in projectId: UUID) -> [ProjectChat] {
        guard let project = data.projects.first(where: { $0.id == projectId }) else { return [] }
        return project.chats.filter { $0.status == .deletedInGemini }
    }

    public func permanentlyDeleteChat(projectId: UUID, chatId: UUID) {
        guard let pIdx = data.projects.firstIndex(where: { $0.id == projectId }) else { return }
        data.projects[pIdx].chats.removeAll { $0.id == chatId && $0.status == .deletedInGemini }
        save()
    }

    public func clearDeletedChats(in projectId: UUID) {
        guard let pIdx = data.projects.firstIndex(where: { $0.id == projectId }) else { return }
        data.projects[pIdx].chats.removeAll { $0.status == .deletedInGemini }
        save()
    }

    public func clearAllDeletedChats() {
        for idx in data.projects.indices {
            data.projects[idx].chats.removeAll { $0.status == .deletedInGemini }
        }
        save()
    }

    // MARK: - Settings

    public func setAlwaysOnTop(_ enabled: Bool) {
        guard data.settings.alwaysOnTop != enabled else { return }
        data.settings.alwaysOnTop = enabled
        save()
        onAlwaysOnTopChanged?(enabled)
    }

    public func setNewChatDelayMs(_ ms: Int) {
        let clamped = min(3000, max(50, ms))
        data.settings.newChatDelayMs = clamped
        save()
    }

    public func setAutoHideDeleted(_ enabled: Bool) {
        data.settings.autoHideDeleted = enabled
        save()
        if enabled {
            syncWithDatabaseNow()
        }
    }

    public func setCustomDatabasePath(_ path: String?) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        data.settings.customDatabasePath = (trimmed?.isEmpty == false) ? trimmed : nil
        save()
        syncWithDatabaseNow()
    }

    public func setToggleWindowHotkey(_ hotkey: HotkeyBinding?) {
        data.settings.toggleWindowHotkey = hotkey
        save()
        onHotkeysChanged?()
    }

    public func setNewChatHotkey(_ hotkey: HotkeyBinding?) {
        data.settings.newChatHotkey = hotkey
        save()
        onHotkeysChanged?()
    }

    public func setNewTemporaryChatHotkey(_ hotkey: HotkeyBinding?) {
        data.settings.newTemporaryChatHotkey = hotkey
        save()
        onHotkeysChanged?()
    }

    public func setAutoCollapseEnabled(_ enabled: Bool) {
        guard data.settings.autoCollapseEnabled != enabled else { return }
        data.settings.autoCollapseEnabled = enabled
        save()
        onAutoCollapseSettingsChanged?()
    }

    public func setAutoCollapseDelaySeconds(_ seconds: Int) {
        let clamped = min(30, max(1, seconds))
        guard data.settings.autoCollapseDelaySeconds != clamped else { return }
        data.settings.autoCollapseDelaySeconds = clamped
        save()
        onAutoCollapseSettingsChanged?()
    }

    public func setLastSelectedProjectId(_ id: UUID?) {
        guard data.settings.lastSelectedProjectId != id else { return }
        data.settings.lastSelectedProjectId = id
        save()
    }

    public func setMainWindowOpenPosition(_ position: MainWindowOpenPosition) {
        guard data.settings.mainWindowOpenPosition != position else { return }
        data.settings.mainWindowOpenPosition = position
        save()
    }

    public func setOrbHoverDelayMs(_ ms: Int) {
        let clamped = min(1500, max(150, ms))
        guard data.settings.orbHoverDelayMs != clamped else { return }
        data.settings.orbHoverDelayMs = clamped
        save()
        onOrbConfigChanged?()
    }

    public func setOrbClickAction(_ action: OrbTriggerAction) {
        guard data.settings.orbClickAction != action else { return }
        data.settings.orbClickAction = action
        save()
        onOrbConfigChanged?()
    }

    public func setOrbHoverAction(_ action: OrbTriggerAction) {
        guard data.settings.orbHoverAction != action else { return }
        data.settings.orbHoverAction = action
        save()
        onOrbConfigChanged?()
    }

    public func setAppearanceMode(_ mode: AppearanceMode) {
        guard data.settings.appearanceMode != mode else { return }
        data.settings.appearanceMode = mode
        save()
        onAppearanceChanged?(mode)
    }

    public func setHideDockIcon(_ hide: Bool) {
        guard data.settings.hideDockIcon != hide else { return }
        data.settings.hideDockIcon = hide
        save()
        onHideDockIconChanged?(hide)
    }

    public func duplicateHotkeyActions() -> Set<HotkeyAction> {
        let grouped = Dictionary(grouping: allHotkeyBindings(), by: \.binding)
        var duplicates = Set<HotkeyAction>()
        for (_, entries) in grouped where entries.count > 1 {
            for entry in entries {
                duplicates.insert(entry.action)
            }
        }
        return duplicates
    }

    public func ensureStorageFileExistsForReveal() -> URL {
        if !fileManager.fileExists(atPath: storageURL.path) {
            save()
        }
        return storageURL
    }

    public func setFailedHotkeys(_ failed: Set<HotkeyAction>) {
        failedHotkeys = failed
    }

    public func allHotkeyBindings() -> [(action: HotkeyAction, binding: HotkeyBinding)] {
        var result: [(action: HotkeyAction, binding: HotkeyBinding)] = []
        if let toggle = data.settings.toggleWindowHotkey {
            result.append((.toggleWindow, toggle))
        }
        if let newChat = data.settings.newChatHotkey {
            result.append((.newChat, newChat))
        }
        if let newTempChat = data.settings.newTemporaryChatHotkey {
            result.append((.newTemporaryChat, newTempChat))
        }
        if data.settings.pinnedHotkeysEnabled {
            for slot in data.settings.pinnedHotkeySlots {
                result.append((.hotkeySlot(slot.id), slot.binding))
            }
        }
        return result
    }

    // MARK: - Database Sync & Snapshot Processing

    public func syncWithDatabaseNow() {
        guard let dbURL = reader.discoverDatabaseURL(customPath: data.settings.customDatabasePath) else {
            resolvedDatabaseURL = nil
            databaseStatus = .notFound
            watcher?.watch(databaseURL: nil)
            return
        }

        resolvedDatabaseURL = dbURL
        watcher?.watch(databaseURL: dbURL)

        do {
            let ids = try reader.fetchConversationIDs(at: dbURL)
            processDatabaseSnapshot(ids, path: dbURL.path)
        } catch {
            databaseStatus = .error(error.localizedDescription)
        }
    }

    public func processDatabaseSnapshot(_ currentIDs: Set<String>, path: String) {
        lastKnownCacheIDs = currentIDs
        databaseStatus = .connected(count: currentIDs.count, path: path)

        var didMutate = false

        // 1. Resolve single active capture if a brand new ID appeared outside baseline & already-tracked IDs
        if let capture = activeCapture {
            let newIDs = currentIDs
                .subtracting(capture.baselineIDs)
                .subtracting(allTrackedConversationIDs)

            if let matchedID = newIDs.sorted().first {
                if let projectId = capture.projectId {
                    if let pIdx = data.projects.firstIndex(where: { $0.id == projectId }),
                       let cIdx = data.projects[pIdx].chats.firstIndex(where: { $0.id == capture.chatId }) {
                        data.projects[pIdx].chats[cIdx].conversationId = matchedID
                        data.projects[pIdx].chats[cIdx].status = .active
                        data.projects[pIdx].chats[cIdx].seenInCache = true
                        didMutate = true
                        let chatTitle = data.projects[pIdx].chats[cIdx].title
                        showToast("已捕获并绑定「\(chatTitle)」")
                    }
                } else if let idx = data.pinnedChats.firstIndex(where: { $0.id == capture.chatId }) {
                    data.pinnedChats[idx].conversationId = matchedID
                    data.pinnedChats[idx].status = .active
                    data.pinnedChats[idx].seenInCache = true
                    missingPinnedChatIDs.remove(capture.chatId)
                    didMutate = true
                    let chatTitle = data.pinnedChats[idx].title
                    showToast("已捕获并绑定「\(chatTitle)」")
                }
                clearActiveCapture()
            }
        }

        // 2. Sync deletion & LRU recovery ONLY for chats explicitly tracked by Castor.
        // Guard against empty DB snapshots (e.g. cache wipe or account reset).
        if !currentIDs.isEmpty {
            for pIdx in data.projects.indices {
                for cIdx in data.projects[pIdx].chats.indices {
                    guard let cid = data.projects[pIdx].chats[cIdx].conversationId else { continue }
                    let present = currentIDs.contains(cid)

                    if present {
                        if !data.projects[pIdx].chats[cIdx].seenInCache {
                            data.projects[pIdx].chats[cIdx].seenInCache = true
                            didMutate = true
                        }
                        if data.projects[pIdx].chats[cIdx].status == .deletedInGemini {
                            data.projects[pIdx].chats[cIdx].status = .active
                            didMutate = true
                        }
                    } else if data.settings.autoHideDeleted,
                              data.projects[pIdx].chats[cIdx].seenInCache,
                              data.projects[pIdx].chats[cIdx].status == .active {
                        data.projects[pIdx].chats[cIdx].status = .deletedInGemini
                        didMutate = true
                    }
                }
            }

            // Pinned chats are NEVER auto-removed/hidden; only flagged gently.
            for idx in data.pinnedChats.indices {
                let pinned = data.pinnedChats[idx]
                guard !pinned.isPending else { continue }
                if currentIDs.contains(pinned.conversationId) {
                    if !pinned.seenInCache {
                        data.pinnedChats[idx].seenInCache = true
                        didMutate = true
                    }
                    missingPinnedChatIDs.remove(pinned.id)
                } else if pinned.seenInCache {
                    missingPinnedChatIDs.insert(pinned.id)
                }
            }
        }

        if didMutate {
            save()
        }
    }

    // MARK: - Toast Helper

    public func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Private Helpers

    private var allTrackedConversationIDs: Set<String> {
        var ids = Set(data.pinnedChats.map(\.conversationId).filter { !$0.isEmpty })
        for project in data.projects {
            for chat in project.chats {
                if let cid = chat.conversationId {
                    ids.insert(cid)
                }
            }
        }
        return ids
    }

    private func readBaselineIDs() -> (ids: Set<String>, available: Bool) {
        guard let dbURL = reader.discoverDatabaseURL(customPath: data.settings.customDatabasePath) else {
            return ([], false)
        }
        resolvedDatabaseURL = dbURL
        watcher?.watch(databaseURL: dbURL)
        do {
            let ids = try reader.fetchConversationIDs(at: dbURL)
            lastKnownCacheIDs = ids
            databaseStatus = .connected(count: ids.count, path: dbURL.path)
            return (ids, true)
        } catch {
            databaseStatus = .error(error.localizedDescription)
            return ([], false)
        }
    }

    private func clearActiveCapture() {
        captureTimeoutTask?.cancel()
        captureTimeoutTask = nil
        activeCapture = nil
        watcher?.setCaptureMode(false)
    }

    private func scheduleCaptureTimeout(for chatId: UUID) {
        captureTimeoutTask?.cancel()
        captureTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled, let self, self.activeCapture?.chatId == chatId else { return }
            let title = self.chatTitle(for: chatId) ?? "待绑定任务"
            self.clearActiveCapture()
            self.showToast("「\(title)」已超过 10 分钟未检测到发送，已停止自动监听")
        }
    }

    private func chatTitle(for chatId: UUID) -> String? {
        for project in data.projects {
            if let chat = project.chats.first(where: { $0.id == chatId }) {
                return chat.title
            }
        }
        return data.pinnedChats.first(where: { $0.id == chatId })?.title
    }

    private func deduplicatePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for path in paths {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            if seen.insert(standardized).inserted {
                result.append(standardized)
            }
        }
        return result
    }

    private static func defaultTimestampSuffix() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: Date())
    }

    private static func defaultTaskTitle() -> String {
        "新任务 \(defaultTimestampSuffix())"
    }

    // MARK: - Atomic Persistence

    public func save() {
        do {
            let directory = storageURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let encoded = try encoder.encode(data)
            try encoded.write(to: storageURL, options: .atomic)
        } catch {
            showToast("保存数据失败: \(error.localizedDescription)")
        }
    }

    private static func loadData(from url: URL, fileManager: FileManager) -> WorkspaceData {
        guard fileManager.fileExists(atPath: url.path),
              let raw = try? Data(contentsOf: url) else {
            return WorkspaceData()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(WorkspaceData.self, from: raw)) ?? WorkspaceData()
    }
}
