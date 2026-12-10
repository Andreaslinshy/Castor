import AppKit
import CastorCore
import ServiceManagement
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case orb
    case hotkeys
    case sync

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .orb: return "悬浮点"
        case .hotkeys: return "快捷键"
        case .sync: return "数据与同步"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .orb: return "circle.inset.filled"
        case .hotkeys: return "keyboard"
        case .sync: return "externaldrive"
        }
    }
}

struct SettingsView: View {
    let store: WorkspaceStore
    let onRecordingStateChanged: (Bool) -> Void

    @State private var selectedTab: SettingsTab = .general
    @State private var toggleHotkey: HotkeyBinding?
    @State private var newChatHotkey: HotkeyBinding?
    @State private var newTemporaryChatHotkey: HotkeyBinding?
    @State private var delayMs: Int = 350
    @State private var autoHideDeleted: Bool = true
    @State private var autoCollapseEnabled: Bool = true
    @State private var autoCollapseDelaySeconds: Int = 3
    @State private var mainWindowOpenPosition: MainWindowOpenPosition = .nearOrb
    @State private var orbClickAction: OrbTriggerAction = .quickNewTask
    @State private var orbHoverAction: OrbTriggerAction = .openMainWindow
    @State private var orbHoverDelayMs: Int = 400
    @State private var appearanceMode: AppearanceMode = .system
    @State private var hideDockIcon: Bool = false
    @State private var pinnedHotkeysEnabled: Bool = false
    @State private var launchAtLogin: Bool = false
    @State private var launchAtLoginError: String?

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()

            Form {
                switch selectedTab {
                case .general:
                    generalTab
                case .orb:
                    orbTab
                case .hotkeys:
                    hotkeysTab
                case .sync:
                    syncTab
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 400)
        .onAppear {
            loadStateFromStore()
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 15))
                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? CastorTheme.accent : CastorTheme.textSecondary)
                    .frame(minWidth: 76)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(
                        isSelected ? CastorTheme.accentSurface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var generalTab: some View {
        Section("外观与系统") {
            Picker("主题外观", selection: Binding(
                get: { appearanceMode },
                set: { newValue in
                    appearanceMode = newValue
                    store.setAppearanceMode(newValue)
                }
            )) {
                Text("跟随系统").tag(AppearanceMode.system)
                Text("浅色").tag(AppearanceMode.light)
                Text("深色").tag(AppearanceMode.dark)
            }

            Toggle("不在 Dock 栏显示", isOn: Binding(
                get: { hideDockIcon },
                set: { newValue in
                    hideDockIcon = newValue
                    store.setHideDockIcon(newValue)
                }
            ))

            if hideDockIcon {
                Text("隐藏 Dock 图标后，可通过全局快捷键或右键桌面悬浮点随时打开主窗口、设置或退出。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("开机自动启动", isOn: Binding(
                get: { launchAtLogin },
                set: { newValue in
                    updateLaunchAtLogin(enabled: newValue)
                }
            ))

            if let launchAtLoginError {
                Text(launchAtLoginError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }

        Section {
            HStack {
                Text("隐藏 Dock 图标后，也可随时从此处、主窗口右上角或悬浮点右键菜单退出应用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("退出 Castor", role: .destructive) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    @ViewBuilder
    private var orbTab: some View {
        Section("自动收起") {
            Toggle("失焦后自动收起为悬浮点", isOn: Binding(
                get: { autoCollapseEnabled },
                set: { newValue in
                    autoCollapseEnabled = newValue
                    store.setAutoCollapseEnabled(newValue)
                }
            ))

            if autoCollapseEnabled {
                Stepper(
                    value: Binding(
                        get: { autoCollapseDelaySeconds },
                        set: { newValue in
                            autoCollapseDelaySeconds = newValue
                            store.setAutoCollapseDelaySeconds(newValue)
                        }
                    ),
                    in: 1...30,
                    step: 1
                ) {
                    HStack {
                        Text("失焦收起延迟")
                        Spacer()
                        Text("\(autoCollapseDelaySeconds) 秒")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            Picker("展开主窗口位置", selection: Binding(
                get: { mainWindowOpenPosition },
                set: { newValue in
                    mainWindowOpenPosition = newValue
                    store.setMainWindowOpenPosition(newValue)
                }
            )) {
                Text("悬浮点旁边").tag(MainWindowOpenPosition.nearOrb)
                Text("恢复原来位置").tag(MainWindowOpenPosition.lastPosition)
            }

            Text("失焦超过设定时间或主窗口被其他应用遮挡时自动收起为悬浮点；开启图钉置顶时不会自动收起。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("悬浮点交互") {
            Picker("轻点悬浮点", selection: Binding(
                get: { orbClickAction },
                set: { newValue in
                    orbClickAction = newValue
                    store.setOrbClickAction(newValue)
                }
            )) {
                Text("快速新建任务").tag(OrbTriggerAction.quickNewTask)
                Text("打开主窗口").tag(OrbTriggerAction.openMainWindow)
                Text("关闭").tag(OrbTriggerAction.disabled)
            }

            Picker("悬停悬浮点", selection: Binding(
                get: { orbHoverAction },
                set: { newValue in
                    orbHoverAction = newValue
                    store.setOrbHoverAction(newValue)
                }
            )) {
                Text("打开主窗口").tag(OrbTriggerAction.openMainWindow)
                Text("快速新建任务").tag(OrbTriggerAction.quickNewTask)
                Text("关闭").tag(OrbTriggerAction.disabled)
            }

            if orbHoverAction != .disabled {
                Stepper(
                    value: Binding(
                        get: { orbHoverDelayMs },
                        set: { newValue in
                            orbHoverDelayMs = newValue
                            store.setOrbHoverDelayMs(newValue)
                        }
                    ),
                    in: 150...1500,
                    step: 50
                ) {
                    HStack {
                        Text("悬停触发时长")
                        Spacer()
                        Text(String(format: "%.2f 秒", Double(orbHoverDelayMs) / 1000.0))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var hotkeysTab: some View {
        let duplicateActions = store.duplicateHotkeyActions()

        Section("全局快捷键") {
            HStack {
                Text("呼出 / 隐藏 Castor 窗口")
                Spacer()
                HotkeyRecorderView(
                    binding: Binding(
                        get: { toggleHotkey },
                        set: { newValue in
                            toggleHotkey = newValue
                            store.setToggleWindowHotkey(newValue)
                        }
                    ),
                    hasConflict: store.failedHotkeys.contains(.toggleWindow),
                    onRecordingStateChanged: onRecordingStateChanged
                )
            }
            if store.failedHotkeys.contains(.toggleWindow) {
                Text(
                    duplicateActions.contains(.toggleWindow)
                    ? "Castor 内部存在重复快捷键绑定，请修改以免互相覆盖。"
                    : "该快捷键注册失败，可能与系统或其他应用快捷键冲突。"
                )
                .font(.caption)
                .foregroundStyle(.red)
            }

            HStack {
                Text("新建普通对话（+新开）")
                Spacer()
                HotkeyRecorderView(
                    binding: Binding(
                        get: { newChatHotkey },
                        set: { newValue in
                            newChatHotkey = newValue
                            store.setNewChatHotkey(newValue)
                        }
                    ),
                    hasConflict: store.failedHotkeys.contains(.newChat),
                    onRecordingStateChanged: onRecordingStateChanged
                )
            }
            if store.failedHotkeys.contains(.newChat) {
                Text(
                    duplicateActions.contains(.newChat)
                    ? "「+新开」快捷键与 Castor 内部其他快捷键重复，请修改。"
                    : "「+新开」快捷键注册失败，可能与系统或其他应用快捷键冲突。"
                )
                .font(.caption)
                .foregroundStyle(.red)
            }

            HStack {
                Text("新建临时对话（+临时）")
                Spacer()
                HotkeyRecorderView(
                    binding: Binding(
                        get: { newTemporaryChatHotkey },
                        set: { newValue in
                            newTemporaryChatHotkey = newValue
                            store.setNewTemporaryChatHotkey(newValue)
                        }
                    ),
                    hasConflict: store.failedHotkeys.contains(.newTemporaryChat),
                    onRecordingStateChanged: onRecordingStateChanged
                )
            }
            if store.failedHotkeys.contains(.newTemporaryChat) {
                Text(
                    duplicateActions.contains(.newTemporaryChat)
                    ? "「+临时」快捷键与 Castor 内部其他快捷键重复，请修改。"
                    : "「+临时」快捷键注册失败，可能与系统或其他应用快捷键冲突。"
                )
                .font(.caption)
                .foregroundStyle(.red)
            }
        }

        Section("常用对话快捷键") {
            Toggle("启用常用对话快捷键", isOn: Binding(
                get: { pinnedHotkeysEnabled },
                set: { newValue in
                    pinnedHotkeysEnabled = newValue
                    store.setPinnedHotkeysEnabled(newValue)
                }
            ))

            if store.data.settings.pinnedHotkeysEnabled {
                ForEach(Array(store.data.settings.pinnedHotkeySlots.enumerated()), id: \.element.id) { index, slot in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("槽位 \(index + 1)")
                                .font(.callout)

                            if let boundChat = store.pinnedChat(for: slot) {
                                Text(boundChat.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }

                            Spacer()

                            HotkeyRecorderView(
                                binding: Binding(
                                    get: { slot.binding },
                                    set: { newValue in
                                        guard let newValue else { return }
                                        store.updateHotkeySlot(id: slot.id, binding: newValue)
                                    }
                                ),
                                hasConflict: store.failedHotkeys.contains(.hotkeySlot(slot.id)),
                                allowClear: false,
                                onRecordingStateChanged: onRecordingStateChanged
                            )

                            Button(role: .destructive) {
                                store.removeHotkeySlot(id: slot.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("删除该快捷键槽位")
                        }

                        if store.failedHotkeys.contains(.hotkeySlot(slot.id)) {
                            Text(
                                duplicateActions.contains(.hotkeySlot(slot.id))
                                ? "槽位 \(index + 1) 与 Castor 内部快捷键重复，请修改"
                                : "槽位 \(index + 1) 注册失败，可能与系统或其他应用快捷键冲突"
                            )
                            .font(.caption)
                            .foregroundStyle(.red)
                        }
                    }
                }

                Button {
                    _ = store.addHotkeySlot()
                } label: {
                    Label("添加快捷键槽位", systemImage: "plus")
                }

                Text("开启后，当至少有 1 条常用对话时，主界面常用对话区顶部会出现对应数量的快捷键槽位（最多不超过已配置数量），直接把常用对话拖入槽位即可绑定。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("基于 Carbon RegisterEventHotKey 实现，无需向系统申请辅助功能或输入监控权限。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var syncTab: some View {
        Section("任务调起与同步") {
            Stepper(
                value: Binding(
                    get: { delayMs },
                    set: { newValue in
                        delayMs = newValue
                        store.setNewChatDelayMs(newValue)
                    }
                ),
                in: 100...2000,
                step: 50
            ) {
                HStack {
                    Text("新对话后挂载目录延迟")
                    Spacer()
                    Text("\(delayMs) ms")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Toggle("在 Gemini 删除后自动移入项目「已移除」", isOn: Binding(
                get: { autoHideDeleted },
                set: { newValue in
                    autoHideDeleted = newValue
                    store.setAutoHideDeleted(newValue)
                }
            ))
        }

        Section("ChatInfo2.store 只读监测") {
            databaseStatusRow

            if let resolved = store.resolvedDatabaseURL {
                Text(resolved.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
            }

            HStack {
                Button("手动选择数据库…") {
                    pickDatabaseFile()
                }
                if store.data.settings.customDatabasePath != nil {
                    Button("恢复自动探测") {
                        store.setCustomDatabasePath(nil)
                    }
                }
                Spacer()
                Button("立即同步") {
                    store.syncWithDatabaseNow()
                }
            }
        }

        Section("本地数据文件") {
            Text(store.storageURL.path)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)

            HStack {
                Button("在 Finder 中显示") {
                    let url = store.ensureStorageFileExistsForReveal()
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var databaseStatusRow: some View {
        switch store.databaseStatus {
        case let .connected(count, _):
            Label("已连接（当前缓存共 \(count) 条有效对话 ID）", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .notFound:
            Label("未找到 ChatInfo2.store（可使用粘贴链接兜底导入）", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case let .error(msg):
            Label("读取失败: \(msg)", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
    }

    private func loadStateFromStore() {
        let s = store.data.settings
        toggleHotkey = s.toggleWindowHotkey
        newChatHotkey = s.newChatHotkey
        newTemporaryChatHotkey = s.newTemporaryChatHotkey
        delayMs = s.newChatDelayMs
        autoHideDeleted = s.autoHideDeleted
        autoCollapseEnabled = s.autoCollapseEnabled
        autoCollapseDelaySeconds = s.autoCollapseDelaySeconds
        mainWindowOpenPosition = s.mainWindowOpenPosition
        orbClickAction = s.orbClickAction
        orbHoverAction = s.orbHoverAction
        orbHoverDelayMs = s.orbHoverDelayMs
        appearanceMode = s.appearanceMode
        hideDockIcon = s.hideDockIcon
        pinnedHotkeysEnabled = s.pinnedHotkeysEnabled
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
        launchAtLoginError = nil
    }

    private func updateLaunchAtLogin(enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginError = "设置开机自启失败（请确保将 Castor.app 放入 /Applications）：\(error.localizedDescription)"
        }
    }

    private func pickDatabaseFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 ChatInfo2.store 文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/com.google.GeminiMacOS/Gemini", isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            store.setCustomDatabasePath(url.path)
        }
    }
}
