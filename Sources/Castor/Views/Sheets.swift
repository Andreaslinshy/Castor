import AppKit
import Carbon
import CastorCore
import SwiftUI

enum ActiveSheet: Identifiable {
    case newTask(projectId: UUID)
    case newProject
    case renameProject(projectId: UUID, currentName: String)
    case importToProject(projectId: UUID)
    case importPinned
    case rebindProjectChat(projectId: UUID, chatId: UUID, currentTitle: String)
    case replacePinnedChat(pinnedId: UUID, currentTitle: String)
    case renameProjectChat(projectId: UUID, chatId: UUID, currentTitle: String)
    case renamePinnedChat(pinnedId: UUID, currentTitle: String)

    var id: String {
        switch self {
        case .newTask(let pid): return "newTask-\(pid)"
        case .newProject: return "newProject"
        case .renameProject(let pid, _): return "renameProject-\(pid)"
        case .importToProject(let pid): return "importProject-\(pid)"
        case .importPinned: return "importPinned"
        case .rebindProjectChat(_, let cid, _): return "rebindChat-\(cid)"
        case .replacePinnedChat(let id, _): return "replacePinned-\(id)"
        case .renameProjectChat(_, let cid, _): return "renameChat-\(cid)"
        case .renamePinnedChat(let id, _): return "renamePinned-\(id)"
        }
    }
}

struct NewProjectSheet: View {
    let store: WorkspaceStore
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var folderPaths: [String] = []
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建项目")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("项目名称")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("如：Castor、MyProject", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit {
                        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            submit()
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("绑定本地文件夹")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        pickFolders()
                    } label: {
                        Label("选择文件夹…", systemImage: "folder.badge.plus")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if folderPaths.isEmpty {
                    Text("发起任务前需绑定至少一个本地文件夹（也可创建后再拖拽添加）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(CastorTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(folderPaths, id: \.self) { path in
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill")
                                    .font(.caption)
                                    .foregroundStyle(CastorTheme.accent)
                                Text(URL(fileURLWithPath: path).lastPathComponent)
                                    .font(.callout)
                                    .lineLimit(1)
                                Spacer()
                                Text(path)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                                Button {
                                    folderPaths.removeAll { $0 == path }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(CastorTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            HStack {
                Spacer()
                Button("取消", role: .cancel) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建项目") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { isFocused = true }
    }

    private func pickFolders() {
        let panel = NSOpenPanel()
        panel.title = "选择要绑定的项目文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                if !folderPaths.contains(path) {
                    folderPaths.append(path)
                }
            }
        }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.addProject(name: trimmed, folderPaths: folderPaths)
        onDismiss()
    }
}

struct NewTaskSheet: View {
    let project: Project
    let store: WorkspaceStore
    let onDismiss: () -> Void

    @State private var title: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建任务 · \(project.name)")
                .font(.title3.weight(.semibold))

            TextField("输入任务名称（留空则用时间戳）", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { submit() }

            if !project.folderPaths.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("将挂载目录：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(project.folderPaths, id: \.self) { path in
                        NewTaskFolderRow(path: path, valid: store.isFolderValid(path))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CastorTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Spacer()
                Button("取消", role: .cancel) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建并打开 Gemini") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!store.canStartNewTask(in: project))
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { isFocused = true }
    }

    private func submit() {
        guard store.canStartNewTask(in: project) else { return }
        let projectId = project.id
        let taskTitle = title
        onDismiss()
        Task {
            await store.startNewTask(in: projectId, title: taskTitle)
        }
    }
}

private struct NewTaskFolderRow: View {
    let path: String
    let valid: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: valid ? "folder.fill" : "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(valid ? CastorTheme.accent : CastorTheme.danger)
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.callout)
                .foregroundStyle(valid ? Color.primary : CastorTheme.danger)
                .lineLimit(1)
            if !valid {
                Text("（失效，将跳过）")
                    .font(.caption)
                    .foregroundStyle(CastorTheme.danger)
            }
        }
    }
}

enum ImportSheetMode {
    case importToProject(projectId: UUID, projectName: String)
    case importPinned
    case rebindProjectChat(projectId: UUID, chatId: UUID, currentTitle: String)
    case replacePinnedChat(pinnedId: UUID, currentTitle: String)
}

struct ImportChatSheet: View {
    let mode: ImportSheetMode
    let store: WorkspaceStore
    let onDismiss: () -> Void

    @State private var title: String = ""
    @State private var rawInput: String = ""
    @State private var errorText: String?
    @FocusState private var isInputFocused: Bool

    private var needsTitleField: Bool {
        switch mode {
        case .importToProject, .importPinned: return true
        case .rebindProjectChat, .replacePinnedChat: return false
        }
    }

    private var headerTitle: String {
        switch mode {
        case .importToProject(_, let name): return "导入对话到「\(name)」"
        case .importPinned: return "导入置顶常用对话"
        case .rebindProjectChat(_, _, let t): return "绑定 / 替换 ID · \(t)"
        case .replacePinnedChat(_, let t): return "原地替换链接 · \(t)"
        }
    }

    private var parsedID: String? {
        URLParser.extractConversationId(from: rawInput)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(headerTitle)
                .font(.title3.weight(.semibold))

            if needsTitleField {
                TextField("显示名称（如：翻译、登录鉴权）", text: $title)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Gemini 网页链接或对话 ID")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("从剪贴板读取") {
                        if let paste = NSPasteboard.general.string(forType: .string) {
                            rawInput = paste.trimmingCharacters(in: .whitespacesAndNewlines)
                            errorText = nil
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                TextField("https://gemini.google.com/app/... 或 c_...", text: $rawInput)
                    .textFieldStyle(.roundedBorder)
                    .focused($isInputFocused)
                    .onChange(of: rawInput) { _, _ in errorText = nil }
                    .onSubmit { submit() }

                if let parsedID {
                    Label("识别 ID: \(parsedID)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(CastorTheme.success)
                } else if !rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label("暂未识别到有效对话 ID", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(CastorTheme.warning)
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(CastorTheme.danger)
            }

            HStack {
                Spacer()
                Button("取消", role: .cancel) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确定") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(parsedID == nil)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { isInputFocused = true }
    }

    private func submit() {
        switch mode {
        case .importToProject(let projectId, _):
            switch store.importChatToProject(projectId: projectId, rawInput: rawInput, title: title) {
            case .success: onDismiss()
            case .failure(let err): errorText = err.localizedDescription
            }
        case .importPinned:
            switch store.addPinnedChat(title: title, rawInput: rawInput) {
            case .success: onDismiss()
            case .failure(let err): errorText = err.localizedDescription
            }
        case .rebindProjectChat(let projectId, let chatId, _):
            switch store.rebindProjectChat(projectId: projectId, chatId: chatId, rawInput: rawInput) {
            case .success: onDismiss()
            case .failure(let err): errorText = err.localizedDescription
            }
        case .replacePinnedChat(let pinnedId, _):
            switch store.replacePinnedChatID(id: pinnedId, rawInput: rawInput) {
            case .success: onDismiss()
            case .failure(let err): errorText = err.localizedDescription
            }
        }
    }
}

struct AddPinnedChatSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case newChat = "新建常用对话"
        case importExisting = "导入已有链接"

        var id: String { rawValue }
    }

    let store: WorkspaceStore
    let onDismiss: () -> Void

    @State private var mode: Mode = .newChat
    @State private var title: String = ""
    @State private var rawInput: String = ""
    @State private var errorText: String?
    @FocusState private var focusedField: FocusField?

    private enum FocusField {
        case title
        case rawInput
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedID: String? {
        URLParser.extractConversationId(from: rawInput)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加常用对话")
                .font(.title3.weight(.semibold))

            Picker("方式", selection: $mode) {
                ForEach(Mode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: mode) { _, newValue in
                errorText = nil
                focusedField = (newValue == .newChat) ? .title : .rawInput
            }

            if mode == .newChat {
                VStack(alignment: .leading, spacing: 6) {
                    Text("对话名称")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("输入常用对话名称（如：翻译、名词解释）", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .title)
                        .onSubmit {
                            if !trimmedTitle.isEmpty {
                                submitNewPinnedChat()
                            }
                        }
                }

                Text("确认后将在 Gemini 中新建对话，发送首条消息即自动记录到常用对话区。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { onDismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("创建并打开 Gemini") { submitNewPinnedChat() }
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmedTitle.isEmpty)
                }
            } else {
                TextField("显示名称（如：翻译、名词解释）", text: $title)
                    .textFieldStyle(.roundedBorder)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Gemini 网页链接或对话 ID")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("从剪贴板粘贴") {
                            if let paste = NSPasteboard.general.string(forType: .string) {
                                rawInput = paste.trimmingCharacters(in: .whitespacesAndNewlines)
                                errorText = nil
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }

                    TextField("https://gemini.google.com/app/... 或 c_...", text: $rawInput)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .rawInput)
                        .onChange(of: rawInput) { _, _ in errorText = nil }
                        .onSubmit { submitImportExisting() }

                    if let parsedID {
                        Label("识别 ID: \(parsedID)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(CastorTheme.success)
                    } else if !rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label("暂未识别到有效对话 ID", systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(CastorTheme.warning)
                    }
                }

                if let errorText {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(CastorTheme.danger)
                }

                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { onDismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("导入") { submitImportExisting() }
                        .buttonStyle(.borderedProminent)
                        .disabled(parsedID == nil)
                }
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { focusedField = .title }
    }

    private func submitNewPinnedChat() {
        let finalTitle = trimmedTitle
        guard !finalTitle.isEmpty else { return }
        onDismiss()
        Task {
            await store.startNewPinnedChat(title: finalTitle)
        }
    }

    private func submitImportExisting() {
        switch store.addPinnedChat(title: title, rawInput: rawInput) {
        case .success:
            onDismiss()
        case .failure(let err):
            errorText = err.localizedDescription
        }
    }
}

struct NameEditorSheet: View {
    let heading: String
    let placeholder: String
    let initialValue: String
    let onSave: (String) -> Void
    let onDismiss: () -> Void

    @State private var value: String
    @FocusState private var isFocused: Bool

    init(
        heading: String,
        placeholder: String,
        initialValue: String,
        onSave: @escaping (String) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.heading = heading
        self.placeholder = placeholder
        self.initialValue = initialValue
        self.onSave = onSave
        self.onDismiss = onDismiss
        self._value = State(initialValue: initialValue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(heading)
                .font(.title3.weight(.semibold))
            TextField(placeholder, text: $value)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit {
                    submit()
                }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { isFocused = true }
    }

    private func submit() {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        onDismiss()
    }
}

@MainActor
private final class WeakNSViewBox {
    weak var view: NSView?
}

private struct RecorderHitTestAnchor: NSViewRepresentable {
    final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    let box: WeakNSViewBox

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        box.view = nsView
    }
}

struct HotkeyRecorderView: View {
    @Binding var binding: HotkeyBinding?
    var hasConflict: Bool = false
    var allowClear: Bool = true
    var onRecordingStateChanged: ((Bool) -> Void)?

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var anchorBox = WeakNSViewBox()

    var body: some View {
        HStack(spacing: 6) {
            Button {
                toggleRecording()
            } label: {
                Text(buttonLabel)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minWidth: 96)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : (hasConflict ? .red : .secondary))
            .background(RecorderHitTestAnchor(box: anchorBox))

            if allowClear && binding != nil && !isRecording {
                Button {
                    binding = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除快捷键")
            }

            if hasConflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .help("该快捷键注册失败，可能与系统或其他应用冲突")
            }
        }
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecording()
        }
    }

    private var buttonLabel: String {
        if isRecording {
            return "请按下组合键…"
        }
        return binding?.displayString ?? "未设置"
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        isRecording = true
        onRecordingStateChanged?(true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            switch event.type {
            case .leftMouseDown, .rightMouseDown:
                let clickedSelf: Bool
                if let view = anchorBox.view,
                   let eventWindow = event.window,
                   eventWindow === view.window {
                    let rectInWindow = view.convert(view.bounds, to: nil)
                    clickedSelf = rectInWindow.contains(event.locationInWindow)
                } else {
                    clickedSelf = false
                }
                stopRecording()
                return clickedSelf ? nil : event

            case .keyDown:
                let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
                let cancelKeys: [UInt16] = [
                    UInt16(kVK_Escape),
                    UInt16(kVK_Return),
                    UInt16(kVK_ANSI_KeypadEnter),
                    UInt16(kVK_Tab)
                ]
                if event.keyCode == UInt16(kVK_Escape) || (cancelKeys.contains(event.keyCode) && flags.isEmpty) {
                    stopRecording()
                    return nil
                }
                if (event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete)) && flags.isEmpty {
                    if allowClear {
                        binding = nil
                    }
                    stopRecording()
                    return nil
                }
                if let captured = HotkeyBinding(keyCode: event.keyCode, modifierFlags: flags) {
                    binding = captured
                    stopRecording()
                    return nil
                }
                return nil

            default:
                return event
            }
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            onRecordingStateChanged?(false)
        }
    }
}
