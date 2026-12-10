import AppKit
import CoreGraphics
import Foundation

public struct LaunchResult: Equatable, Sendable {
    public var launched: Bool
    public var attachedFolders: [String]
    public var skippedFolders: [String]
    public var errorMessage: String?

    public init(
        launched: Bool,
        attachedFolders: [String] = [],
        skippedFolders: [String] = [],
        errorMessage: String? = nil
    ) {
        self.launched = launched
        self.attachedFolders = attachedFolders
        self.skippedFolders = skippedFolders
        self.errorMessage = errorMessage
    }
}

@MainActor
public protocol GeminiLaunching {
    var isGeminiRunning: Bool { get }
    @discardableResult
    func openConversation(id: String) -> Bool
    func openNewChat() async -> LaunchResult
    func openNewTemporaryChat() async -> LaunchResult
    func openNewTask(folderPaths: [String], delayMs: Int) async -> LaunchResult
    func appendFoldersToCurrentChat(folderPaths: [String]) async -> LaunchResult
}

@MainActor
public final class GeminiLauncherService: GeminiLaunching {
    public static let geminiBundleID = "com.google.GeminiMacOS"

    private let workspace: NSWorkspace
    private let fileManager: FileManager

    public init(workspace: NSWorkspace = .shared, fileManager: FileManager = .default) {
        self.workspace = workspace
        self.fileManager = fileManager
    }

    public var isGeminiRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.geminiBundleID).isEmpty
    }

    @discardableResult
    public func openConversation(id: String) -> Bool {
        guard let url = URLParser.deepLinkURL(for: id) else {
            return false
        }
        return workspace.open(url)
    }

    public func openNewChat() async -> LaunchResult {
        await openSimpleDeeplink("googlegemini://newchat", failureMessage: "调起 Gemini 新建对话失败")
    }

    public func openNewTemporaryChat() async -> LaunchResult {
        await openSimpleDeeplink("googlegemini://newtempchat", failureMessage: "调起 Gemini 新建临时对话失败")
    }

    private func openSimpleDeeplink(_ urlString: String, failureMessage: String) async -> LaunchResult {
        guard let geminiAppURL = workspace.urlForApplication(withBundleIdentifier: Self.geminiBundleID) else {
            return LaunchResult(launched: false, errorMessage: "未在系统中找到 Gemini.app")
        }

        let ready = await ensureGeminiRunning(appURL: geminiAppURL)
        guard ready else {
            return LaunchResult(launched: false, errorMessage: "启动 Gemini.app 超时")
        }

        guard let url = URL(string: urlString), workspace.open(url) else {
            return LaunchResult(launched: false, errorMessage: failureMessage)
        }

        return LaunchResult(launched: true)
    }

    public func openNewTask(folderPaths: [String], delayMs: Int) async -> LaunchResult {
        let (validPaths, skippedPaths) = partitionFolders(folderPaths)

        guard let geminiAppURL = workspace.urlForApplication(withBundleIdentifier: Self.geminiBundleID) else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "未在系统中找到 Gemini.app"
            )
        }

        let ready = await ensureGeminiRunning(appURL: geminiAppURL)
        guard ready else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "启动 Gemini.app 超时"
            )
        }

        guard let newChatURL = URL(string: "googlegemini://newchat") else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "无法构造 newchat 协议链接"
            )
        }

        let openedNewChat = workspace.open(newChatURL)
        guard openedNewChat else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "调起 Gemini 新建对话失败"
            )
        }

        let validURLs = validPaths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if !validURLs.isEmpty {
            let clampedDelay = max(50, delayMs)
            try? await Task.sleep(for: .milliseconds(clampedDelay))

            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await workspace.open(validURLs, withApplicationAt: geminiAppURL, configuration: config)
            } catch {
                return LaunchResult(
                    launched: true,
                    attachedFolders: [],
                    skippedFolders: skippedPaths,
                    errorMessage: "新对话已打开，但挂载目录失败: \(error.localizedDescription)"
                )
            }
        }

        return LaunchResult(
            launched: true,
            attachedFolders: validPaths,
            skippedFolders: skippedPaths,
            errorMessage: nil
        )
    }

    public func appendFoldersToCurrentChat(folderPaths: [String]) async -> LaunchResult {
        let (validPaths, skippedPaths) = partitionFolders(folderPaths)
        guard !validPaths.isEmpty else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "该项目没有可挂载的有效目录"
            )
        }

        guard let geminiAppURL = workspace.urlForApplication(withBundleIdentifier: Self.geminiBundleID) else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "未在系统中找到 Gemini.app"
            )
        }

        let ready = await ensureGeminiRunning(appURL: geminiAppURL)
        guard ready else {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "启动 Gemini.app 超时"
            )
        }

        let validURLs = validPaths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        do {
            _ = try await workspace.open(validURLs, withApplicationAt: geminiAppURL, configuration: config)
            return LaunchResult(
                launched: true,
                attachedFolders: validPaths,
                skippedFolders: skippedPaths,
                errorMessage: nil
            )
        } catch {
            return LaunchResult(
                launched: false,
                attachedFolders: [],
                skippedFolders: skippedPaths,
                errorMessage: "追加目录失败: \(error.localizedDescription)"
            )
        }
    }

    private func partitionFolders(_ paths: [String]) -> (valid: [String], skipped: [String]) {
        var valid: [String] = []
        var skipped: [String] = []
        for path in paths {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                valid.append(path)
            } else {
                skipped.append(path)
            }
        }
        return (valid, skipped)
    }

    private func ensureGeminiRunning(appURL: URL) async -> Bool {
        if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: Self.geminiBundleID).first {
            if existing.isFinishedLaunching && hasNormalLayerWindow(pid: existing.processIdentifier) {
                return true
            }
            existing.activate()
            return await waitForWindowReady(pid: existing.processIdentifier, timeoutSeconds: 5.0)
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        do {
            let launchedApp = try await workspace.openApplication(at: appURL, configuration: config)
            let ready = await waitForWindowReady(pid: launchedApp.processIdentifier, timeoutSeconds: 5.0)
            if ready {
                try? await Task.sleep(for: .milliseconds(500))
            }
            return ready
        } catch {
            return false
        }
    }

    private func waitForWindowReady(pid: pid_t, timeoutSeconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            let app = NSRunningApplication(processIdentifier: pid)
            if let app, app.isFinishedLaunching, hasNormalLayerWindow(pid: pid) {
                return true
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching ?? false
    }

    private func hasNormalLayerWindow(pid: pid_t) -> Bool {
        guard let windowInfoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }

        for info in windowInfoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0 else {
                continue
            }
            return true
        }
        return false
    }
}
