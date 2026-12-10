import Foundation
import SQLite3
import XCTest
@testable import CastorCore

// MARK: - Mocks

final class MockDatabaseReader: ConversationDatabaseReading, @unchecked Sendable {
    var discoveredURL: URL?
    var idsToReturn: Set<String> = []
    var errorToThrow: Error?

    func discoverDatabaseURL(customPath: String?) -> URL? {
        discoveredURL
    }

    func fetchConversationIDs(at databaseURL: URL) throws -> Set<String> {
        if let errorToThrow {
            throw errorToThrow
        }
        return idsToReturn
    }
}

@MainActor
final class MockGeminiLauncher: GeminiLaunching {
    var isGeminiRunning: Bool = true
    var openedConversationIDs: [String] = []
    var newChatCalls: Int = 0
    var newTemporaryChatCalls: Int = 0
    var newTaskCalls: [(folderPaths: [String], delayMs: Int)] = []
    var appendFoldersCalls: [[String]] = []

    func openConversation(id: String) -> Bool {
        openedConversationIDs.append(id)
        return true
    }

    func openNewChat() async -> LaunchResult {
        newChatCalls += 1
        return LaunchResult(launched: true)
    }

    func openNewTemporaryChat() async -> LaunchResult {
        newTemporaryChatCalls += 1
        return LaunchResult(launched: true)
    }

    func openNewTask(folderPaths: [String], delayMs: Int) async -> LaunchResult {
        newTaskCalls.append((folderPaths, delayMs))
        let fm = FileManager.default
        let valid = folderPaths.filter {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: $0, isDirectory: &isDir) && isDir.boolValue
        }
        let skipped = folderPaths.filter { !valid.contains($0) }
        return LaunchResult(launched: true, attachedFolders: valid, skippedFolders: skipped)
    }

    func appendFoldersToCurrentChat(folderPaths: [String]) async -> LaunchResult {
        appendFoldersCalls.append(folderPaths)
        return LaunchResult(launched: true, attachedFolders: folderPaths, skippedFolders: [])
    }
}

// MARK: - URLParser Tests

final class URLParserTests: XCTestCase {
    func testExtractSupportedFormats() {
        XCTAssertEqual(
            URLParser.extractConversationId(from: "https://gemini.google.com/u/1/app/0123456789abcdef?pli=1"),
            "0123456789abcdef"
        )
        XCTAssertEqual(
            URLParser.extractConversationId(from: "https://gemini.google.com/app/0123456789abcdef"),
            "0123456789abcdef"
        )
        XCTAssertEqual(
            URLParser.extractConversationId(from: "https://gemini.google.com/gem/custom123/0123456789abcdef"),
            "0123456789abcdef"
        )
        XCTAssertEqual(
            URLParser.extractConversationId(from: "googlegemini://conversation/0123456789abcdef"),
            "0123456789abcdef"
        )
        XCTAssertEqual(
            URLParser.extractConversationId(from: "googlegemini://conversation/c_0123456789abcdef"),
            "0123456789abcdef"
        )
        XCTAssertEqual(
            URLParser.extractConversationId(from: "c_fedcba9876543210"),
            "fedcba9876543210"
        )
        XCTAssertEqual(
            URLParser.extractConversationId(from: "  fedcba9876543210 \n"),
            "fedcba9876543210"
        )
    }

    func testRejectInvalidInputs() {
        XCTAssertNil(URLParser.extractConversationId(from: ""))
        XCTAssertNil(URLParser.extractConversationId(from: "https://example.com/app/0123456789abcdef"))
        XCTAssertNil(URLParser.extractConversationId(from: "https://gemini.google.com/app/"))
        XCTAssertNil(URLParser.extractConversationId(from: "abc"))
        XCTAssertNil(URLParser.extractConversationId(from: "not a valid id"))
    }
}

// MARK: - SQLiteConversationReader Tests

final class SQLiteConversationReaderTests: XCTestCase {
    func testReadWALModeDeduplicatedAndStripped() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CastorSQLiteTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("ChatInfo2.store")
        var writeDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &writeDB), SQLITE_OK)
        defer { sqlite3_close(writeDB) }

        let setupSQL = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE ZCHATINFOSTOREDMODEL (
            Z_PK INTEGER PRIMARY KEY,
            ZCHATUUID VARCHAR,
            ZROBINCONVERSATIONID VARCHAR
        );
        INSERT INTO ZCHATINFOSTOREDMODEL (ZCHATUUID, ZROBINCONVERSATIONID) VALUES
            ('c_1111111111111111', NULL),
            ('c_2222222222222222', ''),
            ('c_3333333333333333', 'c_aaaaaaaaaaaaaaaa'),
            ('c_4444444444444444', 'c_aaaaaaaaaaaaaaaa'),
            ('c_5555555555555555', 'c_bbbbbbbbbbbbbbbb');
        """
        XCTAssertEqual(sqlite3_exec(writeDB, setupSQL, nil, nil, nil), SQLITE_OK)

        // Keep writeDB open without checkpointing, then insert one more row into WAL
        let walInsertSQL = """
        INSERT INTO ZCHATINFOSTOREDMODEL (ZCHATUUID, ZROBINCONVERSATIONID)
        VALUES ('c_6666666666666666', 'c_cccccccccccccccc');
        """
        XCTAssertEqual(sqlite3_exec(writeDB, walInsertSQL, nil, nil, nil), SQLITE_OK)

        let reader = SQLiteConversationReader()
        let ids = try reader.fetchConversationIDs(at: dbURL)

        XCTAssertEqual(ids, ["aaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb", "cccccccccccccccc"])
    }
}

// MARK: - WorkspaceStore Tests

@MainActor
final class WorkspaceStoreTests: XCTestCase {
    private var tempDir: URL!
    private var storageURL: URL!
    private var mockReader: MockDatabaseReader!
    private var mockLauncher: MockGeminiLauncher!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CastorStoreTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        storageURL = tempDir.appendingPathComponent("data.json")
        mockReader = MockDatabaseReader()
        mockReader.discoveredURL = tempDir.appendingPathComponent("ChatInfo2.store")
        mockLauncher = MockGeminiLauncher()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeStore() -> WorkspaceStore {
        WorkspaceStore(
            storageURL: storageURL,
            reader: mockReader,
            launcher: mockLauncher,
            enableWatcher: false
        )
    }

    func testPersistenceRoundTrip() {
        let store1 = makeStore()
        let folderA = tempDir.appendingPathComponent("FolderA", isDirectory: true)
        try? FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)

        let project = store1.addProject(name: "Castor", folderPaths: [folderA.path])
        _ = store1.importChatToProject(projectId: project.id, rawInput: "c_1122334455667788", title: "架构设计")
        _ = store1.addPinnedChat(
            title: "翻译",
            rawInput: "https://gemini.google.com/app/9988776655443322",
            hotkey: HotkeyBinding(keyCode: 18, modifiers: 6144)
        )

        let store2 = makeStore()
        XCTAssertEqual(store2.data.projects.count, 1)
        XCTAssertEqual(store2.data.projects[0].name, "Castor")
        XCTAssertEqual(store2.data.projects[0].folderPaths, [folderA.standardizedFileURL.path])
        XCTAssertEqual(store2.data.projects[0].chats.first?.conversationId, "1122334455667788")
        XCTAssertEqual(store2.data.pinnedChats.count, 1)
        XCTAssertEqual(store2.data.pinnedChats[0].title, "翻译")
        XCTAssertTrue(store2.data.settings.pinnedHotkeysEnabled)
        XCTAssertEqual(store2.data.settings.pinnedHotkeySlots.first?.binding.keyCode, 18)
        XCTAssertEqual(store2.data.settings.pinnedHotkeySlots.first?.pinnedChatId, store2.data.pinnedChats[0].id)
    }

    func testNewTaskCaptureAndIgnoreNonTaskChats() async {
        mockReader.idsToReturn = ["existing_11111111"]
        let store = makeStore()
        store.syncWithDatabaseNow()

        let folder = tempDir.appendingPathComponent("BackendFolder", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = store.addProject(name: "Backend", folderPaths: [folder.path])

        // Non-task chat created directly in Gemini must NOT be auto-imported
        store.processDatabaseSnapshot(["existing_11111111", "casual_chat_222222"], path: "/tmp/db")
        XCTAssertTrue(store.data.projects[0].chats.isEmpty)

        // Start a project task -> baseline captures existing + casual_chat
        mockReader.idsToReturn = ["existing_11111111", "casual_chat_222222"]
        let pending = await store.startNewTask(in: project.id, title: "登录鉴权")
        XCTAssertNotNil(pending)
        XCTAssertEqual(store.data.projects[0].chats[0].status, .pending)
        XCTAssertNotNil(store.activeCapture)

        // User sends first message in Gemini -> new ID appears
        store.processDatabaseSnapshot(
            ["existing_11111111", "casual_chat_222222", "new_task_33333333"],
            path: "/tmp/db"
        )
        XCTAssertNil(store.activeCapture)
        XCTAssertEqual(store.data.projects[0].chats[0].status, .active)
        XCTAssertEqual(store.data.projects[0].chats[0].conversationId, "new_task_33333333")
        XCTAssertTrue(store.data.projects[0].chats[0].seenInCache)
    }

    func testNewTaskBlockedWithoutValidFolder() async {
        let store = makeStore()
        let emptyProject = store.addProject(name: "EmptyProject")
        XCTAssertFalse(store.canStartNewTask(in: emptyProject))

        let resultEmpty = await store.startNewTask(in: emptyProject.id, title: "不可发起")
        XCTAssertNil(resultEmpty)
        XCTAssertTrue(store.data.projects[0].chats.isEmpty)
        XCTAssertTrue(mockLauncher.newTaskCalls.isEmpty)
        XCTAssertEqual(store.toastMessage, "请先为该项目绑定至少一个有效文件夹")

        let missingDir = tempDir.appendingPathComponent("NonExistent", isDirectory: true)
        let invalidOnlyProject = store.addProject(name: "InvalidOnly", folderPaths: [missingDir.path])
        XCTAssertFalse(store.canStartNewTask(in: invalidOnlyProject))

        let resultInvalid = await store.startNewTask(in: invalidOnlyProject.id, title: "不可发起2")
        XCTAssertNil(resultInvalid)
        XCTAssertTrue(store.data.projects[1].chats.isEmpty)
        XCTAssertTrue(mockLauncher.newTaskCalls.isEmpty)
    }

    func testSingleActiveCaptureGuard() async {
        mockReader.idsToReturn = ["base_11111111"]
        let store = makeStore()
        let folder = tempDir.appendingPathComponent("P1Folder", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = store.addProject(name: "P1", folderPaths: [folder.path])

        let taskA = await store.startNewTask(in: project.id, title: "任务A")
        let taskB = await store.startNewTask(in: project.id, title: "任务B")

        XCTAssertEqual(store.activeCapture?.chatId, taskB?.id)
        XCTAssertFalse(store.isActivelyCapturing(chatId: taskA!.id))
        XCTAssertTrue(store.isActivelyCapturing(chatId: taskB!.id))

        store.processDatabaseSnapshot(["base_11111111", "bound_to_b_999999"], path: "/tmp/db")

        let updatedA = store.data.projects[0].chats.first { $0.id == taskA?.id }
        let updatedB = store.data.projects[0].chats.first { $0.id == taskB?.id }
        XCTAssertEqual(updatedA?.status, .pending)
        XCTAssertNil(updatedA?.conversationId)
        XCTAssertEqual(updatedB?.status, .active)
        XCTAssertEqual(updatedB?.conversationId, "bound_to_b_999999")
    }

    func testDeletionDetectionPerProjectAndAutoRecovery() {
        let store = makeStore()
        let p1 = store.addProject(name: "P1")
        let p2 = store.addProject(name: "P2")
        _ = store.importChatToProject(projectId: p1.id, rawInput: "task_11111111", title: "任务1")
        _ = store.importChatToProject(projectId: p2.id, rawInput: "task_33333333", title: "任务2")

        // First sighting marks seenInCache = true
        store.processDatabaseSnapshot(["task_11111111", "task_33333333", "other_22222222"], path: "/tmp/db")
        XCTAssertTrue(store.data.projects[0].chats[0].seenInCache)
        XCTAssertEqual(store.data.projects[0].chats[0].status, .active)

        // Empty DB snapshot must NOT wipe active chats
        store.processDatabaseSnapshot([], path: "/tmp/db")
        XCTAssertEqual(store.data.projects[0].chats[0].status, .active)

        // Missing from non-empty DB -> moved to deletedInGemini per project
        store.processDatabaseSnapshot(["other_22222222"], path: "/tmp/db")
        XCTAssertEqual(store.deletedChats(in: p1.id).count, 1)
        XCTAssertEqual(store.deletedChats(in: p2.id).count, 1)

        // If LRU-evicted chat reappears in DB, it auto-recovers to active
        store.processDatabaseSnapshot(["task_11111111", "other_22222222"], path: "/tmp/db")
        XCTAssertEqual(store.data.projects[0].chats[0].status, .active)
        XCTAssertTrue(store.deletedChats(in: p1.id).isEmpty)
        XCTAssertEqual(store.deletedChats(in: p2.id).count, 1)

        // Clear only P2's deleted chats
        store.clearDeletedChats(in: p2.id)
        XCTAssertTrue(store.deletedChats(in: p2.id).isEmpty)
        XCTAssertEqual(store.data.projects[0].chats.count, 1)
    }

    func testPinnedChatProtectionAndInPlaceReplacement() {
        let store = makeStore()
        let hotkey = HotkeyBinding(keyCode: 18, modifiers: 6144)
        let res = store.addPinnedChat(title: "名词解释", rawInput: "pinned_11111111", hotkey: hotkey)
        guard case let .success(pinned) = res else {
            return XCTFail("Expected pinned chat to succeed")
        }

        store.processDatabaseSnapshot(["pinned_11111111", "other_22222222"], path: "/tmp/db")
        XCTAssertTrue(store.missingPinnedChatIDs.isEmpty)

        // Disappearing from cache flags missingPinnedChatIDs but NEVER removes or hides pinned chat
        store.processDatabaseSnapshot(["other_22222222"], path: "/tmp/db")
        XCTAssertEqual(store.data.pinnedChats.count, 1)
        XCTAssertTrue(store.missingPinnedChatIDs.contains(pinned.id))

        // Replace ID in place preserves title & hotkey and clears missing flag
        let replaceRes = store.replacePinnedChatID(
            id: pinned.id,
            rawInput: "https://gemini.google.com/u/1/app/pinned_new_9999?pli=1"
        )
        if case let .failure(err) = replaceRes {
            XCTFail("Unexpected error: \(err)")
        }
        XCTAssertEqual(store.data.pinnedChats[0].title, "名词解释")
        XCTAssertEqual(store.data.pinnedChats[0].hotkey, hotkey)
        XCTAssertEqual(store.data.pinnedChats[0].conversationId, "pinned_new_9999")
        XCTAssertFalse(store.missingPinnedChatIDs.contains(pinned.id))
    }

    func testInvalidFolderFilteringOnLaunch() async {
        let store = makeStore()
        let validDir = tempDir.appendingPathComponent("ValidDir", isDirectory: true)
        try? FileManager.default.createDirectory(at: validDir, withIntermediateDirectories: true)
        let missingDir = tempDir.appendingPathComponent("MissingDir", isDirectory: true)

        let project = store.addProject(name: "Mixed", folderPaths: [validDir.path, missingDir.path])
        XCTAssertTrue(store.isFolderValid(validDir.path))
        XCTAssertFalse(store.isFolderValid(missingDir.path))

        _ = await store.startNewTask(in: project.id, title: "测试过滤")
        XCTAssertEqual(mockLauncher.newTaskCalls.count, 1)
        XCTAssertEqual(store.toastMessage, "已发起任务，跳过 1 个失效目录")
    }

    func testLegacySettingsDecodeDefaults() throws {
        let legacyJSON = """
        {
          "version": 1,
          "pinnedChats": [],
          "projects": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "SampleProject",
              "folderPaths": ["/tmp"],
              "isExpanded": true,
              "chats": []
            }
          ],
          "settings": {
            "alwaysOnTop": true,
            "newChatDelayMs": 450,
            "autoHideDeleted": false
          }
        }
        """
        try legacyJSON.write(to: storageURL, atomically: true, encoding: .utf8)

        let store = makeStore()
        XCTAssertEqual(store.data.projects.count, 1)
        XCTAssertEqual(store.data.projects[0].name, "SampleProject")
        XCTAssertEqual(store.data.projects[0].tier, .normal)
        XCTAssertTrue(store.data.settings.alwaysOnTop)
        XCTAssertEqual(store.data.settings.newChatDelayMs, 450)
        XCTAssertFalse(store.data.settings.autoHideDeleted)
        XCTAssertEqual(store.data.settings.toggleWindowHotkey, .defaultToggleWindow)
        XCTAssertNil(store.data.settings.newChatHotkey)
        XCTAssertNil(store.data.settings.newTemporaryChatHotkey)
        XCTAssertTrue(store.data.settings.autoCollapseEnabled)
        XCTAssertEqual(store.data.settings.autoCollapseDelaySeconds, 3)
        XCTAssertNil(store.data.settings.lastSelectedProjectId)
        XCTAssertEqual(store.data.settings.mainWindowOpenPosition, .nearOrb)
        XCTAssertEqual(store.data.settings.orbHoverDelayMs, 400)
        XCTAssertEqual(store.data.settings.orbClickAction, .quickNewTask)
        XCTAssertEqual(store.data.settings.orbHoverAction, .openMainWindow)
        XCTAssertEqual(store.data.settings.appearanceMode, .system)
        XCTAssertFalse(store.data.settings.hideDockIcon)
    }

    func testProjectPinArchiveAndReordering() {
        let store = makeStore()
        let p1 = store.addProject(name: "P1")
        let p2 = store.addProject(name: "P2")
        let p3 = store.addProject(name: "P3")

        XCTAssertEqual(store.orderedProjects.map(\.name), ["P1", "P2", "P3"])

        // Pin P3 -> moves to pinned tier at top
        store.setProjectTier(id: p3.id, tier: .pinned)
        XCTAssertEqual(store.orderedProjects.map(\.name), ["P3", "P1", "P2"])
        XCTAssertEqual(store.orderedProjects[0].tier, .pinned)

        // Archive P1 -> moves to archived tier at bottom & collapses
        store.setProjectTier(id: p1.id, tier: .archived)
        XCTAssertEqual(store.orderedProjects.map(\.name), ["P3", "P2", "P1"])
        XCTAssertEqual(store.orderedProjects[2].tier, .archived)
        XCTAssertFalse(store.orderedProjects[2].isExpanded)

        // New project inserts in normal tier, BEFORE archived projects
        let p4 = store.addProject(name: "P4")
        XCTAssertEqual(store.orderedProjects.map(\.name), ["P3", "P2", "P4", "P1"])

        // Move within normal tier works, cannot cross into pinned or archived via moveProject
        XCTAssertFalse(store.canMoveProject(id: p2.id, direction: .up))
        XCTAssertTrue(store.canMoveProject(id: p2.id, direction: .down))
        store.moveProject(id: p2.id, direction: .down)
        XCTAssertEqual(store.orderedProjects.map(\.name), ["P3", "P4", "P2", "P1"])

        // Drag-reorder P2 onto P3 adopts pinned tier
        store.reorderProject(draggedId: p2.id, onto: p3.id)
        XCTAssertEqual(store.orderedProjects[0].id, p2.id)
        XCTAssertEqual(store.orderedProjects[0].tier, .pinned)

        // Unarchive P1 -> returns to normal tier and auto-expands
        store.setProjectTier(id: p1.id, tier: .normal)
        let restoredP1 = store.orderedProjects.first { $0.id == p1.id }
        XCTAssertEqual(restoredP1?.tier, .normal)
        XCTAssertTrue(restoredP1?.isExpanded ?? false)
        _ = p4
    }

    func testDuplicateHotkeyDetectionAndStorageEnsure() {
        let store = makeStore()
        XCTAssertFalse(FileManager.default.fileExists(atPath: storageURL.path))
        let revealedURL = store.ensureStorageFileExistsForReveal()
        XCTAssertEqual(revealedURL, storageURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: storageURL.path))

        let shared = HotkeyBinding.defaultToggleWindow
        store.setPinnedHotkeysEnabled(true)
        let slot = store.addHotkeySlot(binding: shared)

        let duplicates = store.duplicateHotkeyActions()
        XCTAssertTrue(duplicates.contains(.toggleWindow))
        XCTAssertTrue(duplicates.contains(.hotkeySlot(slot.id)))
    }

    func testCanMoveProjectDoesNotMutateObservableState() {
        final class HitBox: @unchecked Sendable { var hit = false }
        let store = makeStore()
        let p1 = store.addProject(name: "P1")
        let p2 = store.addProject(name: "P2")

        let box = HitBox()
        withObservationTracking {
            _ = store.orderedProjects
            _ = store.canMoveProject(id: p1.id, direction: .down)
            _ = store.canMoveProject(id: p2.id, direction: .up)
        } onChange: {
            box.hit = true
        }
        XCTAssertFalse(box.hit, "Read-only view queries must never trigger @Observable invalidation")
    }

    func testProjectChatsSortedByLastOpenedAt() {
        let store = makeStore()
        let project = store.addProject(name: "P1")
        guard case let .success(chatA) = store.importChatToProject(projectId: project.id, rawInput: "chat_aaaaaaaa", title: "任务A") else {
            return XCTFail("Expected chatA")
        }
        Thread.sleep(forTimeInterval: 0.015)
        guard case let .success(chatB) = store.importChatToProject(projectId: project.id, rawInput: "chat_bbbbbbbb", title: "任务B") else {
            return XCTFail("Expected chatB")
        }

        // Initially newest created (chatB) is at the top
        XCTAssertEqual(store.data.projects[0].chats.map(\.id), [chatB.id, chatA.id])

        // Clicking older chatA updates lastOpenedAt and moves it to the top
        Thread.sleep(forTimeInterval: 0.015)
        store.openProjectChat(chatA)

        XCTAssertEqual(store.data.projects[0].chats.map(\.id), [chatA.id, chatB.id])
        XCTAssertNotNil(store.data.projects[0].chats[0].lastOpenedAt)

        // Persisted after reload
        let reloaded = makeStore()
        XCTAssertEqual(reloaded.data.projects[0].chats.map(\.id), [chatA.id, chatB.id])
        XCTAssertNotNil(reloaded.data.projects[0].chats[0].lastOpenedAt)
    }

    func testHotkeySlotPoolVisibleCountBindSwapUnbindAndPinnedMRU() {
        let store = makeStore()
        store.setPinnedHotkeysEnabled(true)
        // Default 3 slots created; with 0 pinned chats, visibleHotkeySlots must be empty
        XCTAssertEqual(store.data.settings.pinnedHotkeySlots.count, 3)
        XCTAssertTrue(store.visibleHotkeySlots.isEmpty)

        guard case let .success(p1) = store.addPinnedChat(title: "翻译", rawInput: "pin_11111111") else {
            return XCTFail("Expected p1")
        }
        Thread.sleep(forTimeInterval: 0.015)
        guard case let .success(p2) = store.addPinnedChat(title: "解释", rawInput: "pin_22222222") else {
            return XCTFail("Expected p2")
        }

        // 2 pinned chats + 3 slots -> only 2 slots visible
        XCTAssertEqual(store.visibleHotkeySlots.count, 2)
        XCTAssertEqual(store.unboundPinnedChats.map(\.id), [p2.id, p1.id])

        // Opening older p1 updates lastOpenedAt and sorts unboundPinnedChats by MRU
        Thread.sleep(forTimeInterval: 0.015)
        store.openPinnedChat(p1)
        XCTAssertEqual(store.unboundPinnedChats.map(\.id), [p1.id, p2.id])

        let slot1 = store.visibleHotkeySlots[0]
        let slot2 = store.visibleHotkeySlots[1]

        // Bind p1 to slot1 -> p1 leaves unbound list (Scheme B dedup)
        store.bindPinnedChat(p1.id, toSlot: slot1.id)
        XCTAssertEqual(store.pinnedChat(for: store.visibleHotkeySlots[0])?.id, p1.id)
        XCTAssertEqual(store.unboundPinnedChats.map(\.id), [p2.id])

        // Replace slot1 with p2 -> p1 returns to unbound list
        store.bindPinnedChat(p2.id, toSlot: slot1.id)
        XCTAssertEqual(store.pinnedChat(for: store.visibleHotkeySlots[0])?.id, p2.id)
        XCTAssertEqual(store.unboundPinnedChats.map(\.id), [p1.id])

        // Bind p1 to slot2, then drag p2 onto slot2 -> swaps p2 and p1
        store.bindPinnedChat(p1.id, toSlot: slot2.id)
        XCTAssertTrue(store.unboundPinnedChats.isEmpty)
        store.bindPinnedChat(p2.id, toSlot: slot2.id)
        XCTAssertEqual(store.pinnedChat(for: store.visibleHotkeySlots[0])?.id, p1.id)
        XCTAssertEqual(store.pinnedChat(for: store.visibleHotkeySlots[1])?.id, p2.id)

        // In-place ID replacement preserves slot binding
        _ = store.replacePinnedChatID(id: p1.id, rawInput: "pin_11119999")
        XCTAssertEqual(store.pinnedChat(for: store.visibleHotkeySlots[0])?.conversationId, "pin_11119999")

        // Open slot triggers launcher
        store.openHotkeySlot(id: slot1.id)
        XCTAssertEqual(mockLauncher.openedConversationIDs.last, "pin_11119999")

        // Unbind returns p1 to unbound list without deleting it
        store.unbindHotkeySlot(id: slot1.id)
        XCTAssertNil(store.pinnedChat(for: store.visibleHotkeySlots[0]))
        XCTAssertEqual(store.unboundPinnedChats.map(\.id), [p1.id])

        // Removing p2 clears slot2 and shrinks visible slots back to 1
        store.removePinnedChat(id: p2.id)
        XCTAssertEqual(store.visibleHotkeySlots.count, 1)
        XCTAssertNil(store.data.settings.pinnedHotkeySlots[1].pinnedChatId)

        // Turning off preserves slots & bindings, clears allHotkeyBindings for slots
        store.bindPinnedChat(p1.id, toSlot: slot1.id)
        store.setPinnedHotkeysEnabled(false)
        XCTAssertTrue(store.visibleHotkeySlots.isEmpty)
        XCTAssertEqual(store.allHotkeyBindings().count, 1) // only toggleWindow
        store.setPinnedHotkeysEnabled(true)
        XCTAssertEqual(store.pinnedChat(for: store.visibleHotkeySlots[0])?.id, p1.id)
    }

    func testSlotBindAndUnbindDoNotReRegisterGlobalHotkeys() {
        final class CounterBox: @unchecked Sendable { var count = 0 }
        let store = makeStore()
        let box = CounterBox()
        store.onHotkeysChanged = {
            box.count += 1
        }

        store.setPinnedHotkeysEnabled(true)
        XCTAssertEqual(box.count, 1)

        let extraSlot = store.addHotkeySlot()
        XCTAssertEqual(box.count, 2)

        store.updateHotkeySlot(id: extraSlot.id, binding: HotkeyBinding(keyCode: 23, modifiers: 6144))
        XCTAssertEqual(box.count, 3)

        guard case let .success(p1) = store.addPinnedChat(title: "翻译", rawInput: "pin_bind_1111") else {
            return XCTFail("Expected p1")
        }

        // Binding, unbinding, and removing a pinned chat only change UI/data, never Carbon registrations
        store.bindPinnedChat(p1.id, toSlot: extraSlot.id)
        XCTAssertEqual(box.count, 3)

        store.unbindHotkeySlot(id: extraSlot.id)
        XCTAssertEqual(box.count, 3)

        store.bindPinnedChat(p1.id, toSlot: extraSlot.id)
        store.removePinnedChat(id: p1.id)
        XCTAssertEqual(box.count, 3)

        store.removeHotkeySlot(id: extraSlot.id)
        XCTAssertEqual(box.count, 4)
    }

    func testStandaloneNewChatAndNewTemporaryChatDoNotRecordOrCapture() async {
        let store = makeStore()
        mockReader.discoveredURL = URL(fileURLWithPath: "/tmp/fake.store")
        mockReader.idsToReturn = ["existing_1"]
        store.syncWithDatabaseNow()

        await store.openNewChat()
        await store.openNewTemporaryChat()

        XCTAssertEqual(mockLauncher.newChatCalls, 1)
        XCTAssertEqual(mockLauncher.newTemporaryChatCalls, 1)
        XCTAssertTrue(store.data.pinnedChats.isEmpty)
        XCTAssertTrue(store.data.projects.isEmpty)
        XCTAssertNil(store.activeCapture)
    }

    func testStartNewPinnedChatCapturesAndSupportsCancelAndManualBind() async {
        let store = makeStore()
        let dbURL = URL(fileURLWithPath: "/tmp/fake.store")
        mockReader.discoveredURL = dbURL
        mockReader.idsToReturn = ["existing_1"]
        store.syncWithDatabaseNow()

        // 1. Start named pinned chat -> creates pending PinnedChat, starts capture, launches new chat
        let pending = await store.startNewPinnedChat(title: "英语润色")
        XCTAssertEqual(mockLauncher.newChatCalls, 1)
        XCTAssertTrue(pending.isPending)
        XCTAssertEqual(pending.status, .pending)
        XCTAssertEqual(store.data.pinnedChats.count, 1)
        XCTAssertEqual(store.activeCapture?.chatId, pending.id)
        XCTAssertNil(store.activeCapture?.projectId)

        // Cannot open before binding ID
        store.openPinnedChat(pending)
        XCTAssertTrue(mockLauncher.openedConversationIDs.isEmpty)

        // Snapshot with only existing ID does NOT bind
        store.processDatabaseSnapshot(["existing_1"], path: dbURL.path)
        XCTAssertTrue(store.data.pinnedChats[0].isPending)
        XCTAssertNotNil(store.activeCapture)

        // Snapshot with newly created ID binds and activates pending pinned chat
        store.processDatabaseSnapshot(["existing_1", "pinned_new_42"], path: dbURL.path)
        XCTAssertFalse(store.data.pinnedChats[0].isPending)
        XCTAssertEqual(store.data.pinnedChats[0].status, .active)
        XCTAssertEqual(store.data.pinnedChats[0].conversationId, "pinned_new_42")
        XCTAssertTrue(store.data.pinnedChats[0].seenInCache)
        XCTAssertNil(store.activeCapture)

        // 2. Cancel removes pending pinned chat & clears active capture & slot reference
        store.setPinnedHotkeysEnabled(true)
        let pendingCancel = await store.startNewPinnedChat(title: "待取消")
        let slotId = store.data.settings.pinnedHotkeySlots[0].id
        store.bindPinnedChat(pendingCancel.id, toSlot: slotId)
        XCTAssertEqual(store.data.settings.pinnedHotkeySlots[0].pinnedChatId, pendingCancel.id)

        store.cancelPendingPinnedChat(id: pendingCancel.id)
        XCTAssertNil(store.activeCapture)
        XCTAssertFalse(store.data.pinnedChats.contains { $0.id == pendingCancel.id })
        XCTAssertNil(store.data.settings.pinnedHotkeySlots[0].pinnedChatId)

        // 3. Manual replacePinnedChatID activates pending pinned chat and clears capture
        let pendingManual = await store.startNewPinnedChat(title: "手动绑定")
        XCTAssertNotNil(store.activeCapture)
        let manualResult = store.replacePinnedChatID(id: pendingManual.id, rawInput: "https://gemini.google.com/app/manual_7788")
        if case let .failure(err) = manualResult {
            return XCTFail("Expected success, got \(err)")
        }
        XCTAssertNil(store.activeCapture)
        let bound = store.data.pinnedChats.first { $0.id == pendingManual.id }
        XCTAssertEqual(bound?.status, .active)
        XCTAssertEqual(bound?.conversationId, "manual_7788")
    }

    func testNewChatAndTemporaryChatHotkeysPersistAndDetectDuplicates() {
        let store = makeStore()
        let newChatKey = HotkeyBinding(keyCode: 45, modifiers: 6144) // ^⌥N
        let tempChatKey = HotkeyBinding(keyCode: 17, modifiers: 6144) // ^⌥T

        store.setNewChatHotkey(newChatKey)
        store.setNewTemporaryChatHotkey(tempChatKey)

        let bindings = store.allHotkeyBindings()
        XCTAssertTrue(bindings.contains { $0.action == .newChat && $0.binding == newChatKey })
        XCTAssertTrue(bindings.contains { $0.action == .newTemporaryChat && $0.binding == tempChatKey })
        XCTAssertTrue(store.duplicateHotkeyActions().isEmpty)

        // Conflict with toggleWindow
        store.setNewTemporaryChatHotkey(.defaultToggleWindow)
        let duplicates = store.duplicateHotkeyActions()
        XCTAssertTrue(duplicates.contains(.toggleWindow))
        XCTAssertTrue(duplicates.contains(.newTemporaryChat))

        // Persistence round-trip
        let reloaded = makeStore()
        XCTAssertEqual(reloaded.data.settings.newChatHotkey, newChatKey)
        XCTAssertEqual(reloaded.data.settings.newTemporaryChatHotkey, .defaultToggleWindow)
    }
}

// MARK: - WindowOcclusionHelper Tests

final class WindowOcclusionHelperTests: XCTestCase {
    func testToQuartzRectConversion() {
        // Primary screen height = 1000, AppKit frame bottom-left (100, 200), size 480x600 -> top is y=800 in AppKit -> Quartz y = 1000 - 800 = 200
        let appKit = CGRect(x: 100, y: 200, width: 480, height: 600)
        let quartz = WindowOcclusionHelper.toQuartzRect(appKit, primaryScreenHeight: 1000)
        XCTAssertEqual(quartz, CGRect(x: 100, y: 200, width: 480, height: 600))
    }

    func testOcclusionDetectionThreshold() {
        let primaryHeight: CGFloat = 1000
        // Main window in Quartz: x=100, y=200, w=400, h=500 (area = 200,000)
        let mainAppKit = CGRect(x: 100, y: 300, width: 400, height: 500)

        // Disjoint window -> not occluded
        XCTAssertFalse(WindowOcclusionHelper.isOccluded(
            mainAppKitFrame: mainAppKit,
            aboveQuartzRects: [CGRect(x: 600, y: 200, width: 400, height: 500)],
            primaryScreenHeight: primaryHeight
        ))

        // Small edge overlap (50x100 = 5,000 = 2.5% < 15%) -> not occluded
        XCTAssertFalse(WindowOcclusionHelper.isOccluded(
            mainAppKitFrame: mainAppKit,
            aboveQuartzRects: [CGRect(x: 450, y: 200, width: 200, height: 100)],
            primaryScreenHeight: primaryHeight
        ))

        // Substantial overlap (200x200 = 40,000 = 20% >= 15%) -> occluded
        XCTAssertTrue(WindowOcclusionHelper.isOccluded(
            mainAppKitFrame: mainAppKit,
            aboveQuartzRects: [CGRect(x: 100, y: 200, width: 200, height: 200)],
            primaryScreenHeight: primaryHeight
        ))
    }
}
