import AppKit
import Carbon
import Foundation

public struct HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public static let defaultToggleWindow = HotkeyBinding(
        keyCode: 5, // G
        modifiers: UInt32(controlKey | optionKey) // 6144
    )

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public init?(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        var carbonModifiers: UInt32 = 0
        if modifierFlags.contains(.control) { carbonModifiers |= UInt32(controlKey) }
        if modifierFlags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
        if modifierFlags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
        if modifierFlags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }

        // Require at least one non-shift modifier for global hotkeys
        let hasPrimaryModifier = (carbonModifiers & UInt32(controlKey | optionKey | cmdKey)) != 0
        guard hasPrimaryModifier else { return nil }

        self.keyCode = UInt32(keyCode)
        self.modifiers = carbonModifiers
    }

    public var displayString: String {
        var parts = ""
        if (modifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (modifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (modifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (modifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        parts += Self.keyName(for: keyCode)
        return parts
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_DownArrow: return "↓"
        case kVK_UpArrow: return "↑"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "#\(keyCode)"
        }
    }
}

public enum ChatStatus: String, Codable, Sendable {
    case pending
    case active
    case deletedInGemini
}

public struct HotkeySlot: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var binding: HotkeyBinding
    public var pinnedChatId: UUID?

    public init(
        id: UUID = UUID(),
        binding: HotkeyBinding,
        pinnedChatId: UUID? = nil
    ) {
        self.id = id
        self.binding = binding
        self.pinnedChatId = pinnedChatId
    }
}

public struct PinnedChat: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var conversationId: String
    public var status: ChatStatus
    public var hotkey: HotkeyBinding?
    public var seenInCache: Bool
    public var createdAt: Date
    public var lastOpenedAt: Date?

    public var isPending: Bool {
        status == .pending || conversationId.isEmpty
    }

    public var sortTimestamp: Date {
        lastOpenedAt ?? createdAt
    }

    public init(
        id: UUID = UUID(),
        title: String,
        conversationId: String,
        status: ChatStatus = .active,
        hotkey: HotkeyBinding? = nil,
        seenInCache: Bool = false,
        createdAt: Date = Date(),
        lastOpenedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.conversationId = conversationId
        self.status = status
        self.hotkey = hotkey
        self.seenInCache = seenInCache
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case conversationId
        case status
        case hotkey
        case seenInCache
        case createdAt
        case lastOpenedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        let decodedConversationId = try container.decode(String.self, forKey: .conversationId)
        self.conversationId = decodedConversationId
        self.status = try container.decodeIfPresent(ChatStatus.self, forKey: .status)
            ?? (decodedConversationId.isEmpty ? .pending : .active)
        self.hotkey = try container.decodeIfPresent(HotkeyBinding.self, forKey: .hotkey)
        self.seenInCache = try container.decodeIfPresent(Bool.self, forKey: .seenInCache) ?? false
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.lastOpenedAt = try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
    }
}

public struct ProjectChat: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var conversationId: String?
    public var status: ChatStatus
    public var seenInCache: Bool
    public var createdAt: Date
    public var lastOpenedAt: Date?

    public var sortTimestamp: Date {
        lastOpenedAt ?? createdAt
    }

    public init(
        id: UUID = UUID(),
        title: String,
        conversationId: String? = nil,
        status: ChatStatus = .active,
        seenInCache: Bool = false,
        createdAt: Date = Date(),
        lastOpenedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.conversationId = conversationId
        self.status = status
        self.seenInCache = seenInCache
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case conversationId
        case status
        case seenInCache
        case createdAt
        case lastOpenedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.conversationId = try container.decodeIfPresent(String.self, forKey: .conversationId)
        self.status = try container.decode(ChatStatus.self, forKey: .status)
        self.seenInCache = try container.decodeIfPresent(Bool.self, forKey: .seenInCache) ?? false
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.lastOpenedAt = try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
    }
}

public enum MainWindowOpenPosition: String, Codable, CaseIterable, Sendable {
    case nearOrb
    case lastPosition
}

public enum OrbTriggerAction: String, Codable, CaseIterable, Sendable {
    case quickNewTask
    case openMainWindow
    case disabled
}

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark
}

public enum ProjectTier: String, Codable, CaseIterable, Sendable {
    case pinned
    case normal
    case archived
}

public struct Project: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var folderPaths: [String]
    public var isExpanded: Bool
    public var tier: ProjectTier
    public var chats: [ProjectChat]

    public init(
        id: UUID = UUID(),
        name: String,
        folderPaths: [String] = [],
        isExpanded: Bool = true,
        tier: ProjectTier = .normal,
        chats: [ProjectChat] = []
    ) {
        self.id = id
        self.name = name
        self.folderPaths = folderPaths
        self.isExpanded = isExpanded
        self.tier = tier
        self.chats = chats
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case folderPaths
        case isExpanded
        case tier
        case chats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.folderPaths = try container.decodeIfPresent([String].self, forKey: .folderPaths) ?? []
        self.isExpanded = try container.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? true
        self.tier = try container.decodeIfPresent(ProjectTier.self, forKey: .tier) ?? .normal
        self.chats = try container.decodeIfPresent([ProjectChat].self, forKey: .chats) ?? []
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var alwaysOnTop: Bool
    public var newChatDelayMs: Int
    public var autoHideDeleted: Bool
    public var customDatabasePath: String?
    public var toggleWindowHotkey: HotkeyBinding?
    public var newChatHotkey: HotkeyBinding?
    public var newTemporaryChatHotkey: HotkeyBinding?
    public var autoCollapseEnabled: Bool
    public var autoCollapseDelaySeconds: Int
    public var lastSelectedProjectId: UUID?
    public var mainWindowOpenPosition: MainWindowOpenPosition
    public var orbHoverDelayMs: Int
    public var orbClickAction: OrbTriggerAction
    public var orbHoverAction: OrbTriggerAction
    public var appearanceMode: AppearanceMode
    public var hideDockIcon: Bool
    public var pinnedHotkeysEnabled: Bool
    public var pinnedHotkeySlots: [HotkeySlot]

    public init(
        alwaysOnTop: Bool = false,
        newChatDelayMs: Int = 350,
        autoHideDeleted: Bool = true,
        customDatabasePath: String? = nil,
        toggleWindowHotkey: HotkeyBinding? = .defaultToggleWindow,
        newChatHotkey: HotkeyBinding? = nil,
        newTemporaryChatHotkey: HotkeyBinding? = nil,
        autoCollapseEnabled: Bool = true,
        autoCollapseDelaySeconds: Int = 3,
        lastSelectedProjectId: UUID? = nil,
        mainWindowOpenPosition: MainWindowOpenPosition = .nearOrb,
        orbHoverDelayMs: Int = 400,
        orbClickAction: OrbTriggerAction = .quickNewTask,
        orbHoverAction: OrbTriggerAction = .openMainWindow,
        appearanceMode: AppearanceMode = .system,
        hideDockIcon: Bool = false,
        pinnedHotkeysEnabled: Bool = false,
        pinnedHotkeySlots: [HotkeySlot] = []
    ) {
        self.alwaysOnTop = alwaysOnTop
        self.newChatDelayMs = newChatDelayMs
        self.autoHideDeleted = autoHideDeleted
        self.customDatabasePath = customDatabasePath
        self.toggleWindowHotkey = toggleWindowHotkey
        self.newChatHotkey = newChatHotkey
        self.newTemporaryChatHotkey = newTemporaryChatHotkey
        self.autoCollapseEnabled = autoCollapseEnabled
        self.autoCollapseDelaySeconds = autoCollapseDelaySeconds
        self.lastSelectedProjectId = lastSelectedProjectId
        self.mainWindowOpenPosition = mainWindowOpenPosition
        self.orbHoverDelayMs = orbHoverDelayMs
        self.orbClickAction = orbClickAction
        self.orbHoverAction = orbHoverAction
        self.appearanceMode = appearanceMode
        self.hideDockIcon = hideDockIcon
        self.pinnedHotkeysEnabled = pinnedHotkeysEnabled
        self.pinnedHotkeySlots = pinnedHotkeySlots
    }

    private enum CodingKeys: String, CodingKey {
        case alwaysOnTop
        case newChatDelayMs
        case autoHideDeleted
        case customDatabasePath
        case toggleWindowHotkey
        case newChatHotkey
        case newTemporaryChatHotkey
        case autoCollapseEnabled
        case autoCollapseDelaySeconds
        case lastSelectedProjectId
        case mainWindowOpenPosition
        case orbHoverDelayMs
        case orbClickAction
        case orbHoverAction
        case appearanceMode
        case hideDockIcon
        case pinnedHotkeysEnabled
        case pinnedHotkeySlots
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.alwaysOnTop = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        self.newChatDelayMs = try container.decodeIfPresent(Int.self, forKey: .newChatDelayMs) ?? 350
        self.autoHideDeleted = try container.decodeIfPresent(Bool.self, forKey: .autoHideDeleted) ?? true
        self.customDatabasePath = try container.decodeIfPresent(String.self, forKey: .customDatabasePath)
        if container.contains(.toggleWindowHotkey) {
            self.toggleWindowHotkey = try container.decodeIfPresent(HotkeyBinding.self, forKey: .toggleWindowHotkey)
        } else {
            self.toggleWindowHotkey = .defaultToggleWindow
        }
        self.newChatHotkey = try container.decodeIfPresent(HotkeyBinding.self, forKey: .newChatHotkey)
        self.newTemporaryChatHotkey = try container.decodeIfPresent(HotkeyBinding.self, forKey: .newTemporaryChatHotkey)
        self.autoCollapseEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoCollapseEnabled) ?? true
        self.autoCollapseDelaySeconds = try container.decodeIfPresent(Int.self, forKey: .autoCollapseDelaySeconds) ?? 3
        self.lastSelectedProjectId = try container.decodeIfPresent(UUID.self, forKey: .lastSelectedProjectId)
        self.mainWindowOpenPosition = try container.decodeIfPresent(MainWindowOpenPosition.self, forKey: .mainWindowOpenPosition) ?? .nearOrb
        self.orbHoverDelayMs = try container.decodeIfPresent(Int.self, forKey: .orbHoverDelayMs) ?? 400
        self.orbClickAction = try container.decodeIfPresent(OrbTriggerAction.self, forKey: .orbClickAction) ?? .quickNewTask
        self.orbHoverAction = try container.decodeIfPresent(OrbTriggerAction.self, forKey: .orbHoverAction) ?? .openMainWindow
        self.appearanceMode = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        self.hideDockIcon = try container.decodeIfPresent(Bool.self, forKey: .hideDockIcon) ?? false
        self.pinnedHotkeysEnabled = try container.decodeIfPresent(Bool.self, forKey: .pinnedHotkeysEnabled) ?? false
        self.pinnedHotkeySlots = try container.decodeIfPresent([HotkeySlot].self, forKey: .pinnedHotkeySlots) ?? []
    }
}

public struct WorkspaceData: Codable, Equatable, Sendable {
    public var version: Int
    public var pinnedChats: [PinnedChat]
    public var projects: [Project]
    public var settings: AppSettings

    public init(
        version: Int = 1,
        pinnedChats: [PinnedChat] = [],
        projects: [Project] = [],
        settings: AppSettings = AppSettings()
    ) {
        self.version = version
        self.pinnedChats = pinnedChats
        self.projects = projects
        self.settings = settings
    }
}

public enum DatabaseConnectionStatus: Equatable, Sendable {
    case connected(count: Int, path: String)
    case notFound
    case error(String)
}

public struct PendingCapture: Equatable, Sendable {
    public var projectId: UUID?
    public var chatId: UUID
    public var baselineIDs: Set<String>
    public var startedAt: Date

    public init(projectId: UUID? = nil, chatId: UUID, baselineIDs: Set<String>, startedAt: Date = Date()) {
        self.projectId = projectId
        self.chatId = chatId
        self.baselineIDs = baselineIDs
        self.startedAt = startedAt
    }
}
