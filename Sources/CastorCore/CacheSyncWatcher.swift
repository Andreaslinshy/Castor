import CoreServices
import Foundation

@MainActor
public final class CacheSyncWatcher {
    private final class CallbackContext: @unchecked Sendable {
        weak var watcher: CacheSyncWatcher?
        init(watcher: CacheSyncWatcher) {
            self.watcher = watcher
        }
    }

    private let onDatabaseChange: @MainActor () -> Void
    private let streamQueue = DispatchQueue(label: "com.castor.cache-sync-watcher", qos: .utility)

    private var stream: FSEventStreamRef?
    private var watchedDirectoryPath: String?
    private var debounceTask: Task<Void, Never>?
    private var capturePollingTask: Task<Void, Never>?
    private var isCaptureMode = false

    public init(onDatabaseChange: @escaping @MainActor () -> Void) {
        self.onDatabaseChange = onDatabaseChange
    }

    public func watch(databaseURL: URL?) {
        let newDirPath = databaseURL?.deletingLastPathComponent().path
        if newDirPath == watchedDirectoryPath, stream != nil {
            return
        }

        stopStream()
        watchedDirectoryPath = newDirPath

        guard let newDirPath else { return }

        let contextBox = CallbackContext(watcher: self)
        let retainedPtr = Unmanaged.passRetained(contextBox).toOpaque()

        var streamContext = FSEventStreamContext(
            version: 0,
            info: retainedPtr,
            retain: { ptr in
                guard let ptr else { return nil }
                _ = Unmanaged<CallbackContext>.fromOpaque(ptr).retain()
                return ptr
            },
            release: { ptr in
                guard let ptr else { return }
                Unmanaged<CallbackContext>.fromOpaque(ptr).release()
            },
            copyDescription: nil
        )

        let pathsToWatch = [newDirPath] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagUseCFTypes
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, eventPaths, _, _ in
            guard let info = clientCallBackInfo else { return }
            let box = Unmanaged<CallbackContext>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            let relevant = paths.contains { $0.contains("ChatInfo2.store") }
            guard relevant else { return }

            Task { @MainActor in
                box.watcher?.scheduleDebouncedChange()
            }
        }

        guard let createdStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &streamContext,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,
            flags
        ) else {
            Unmanaged<CallbackContext>.fromOpaque(retainedPtr).release()
            return
        }

        // FSEventStreamContext retained the context during creation; release our initial retain.
        Unmanaged<CallbackContext>.fromOpaque(retainedPtr).release()

        FSEventStreamSetDispatchQueue(createdStream, streamQueue)
        FSEventStreamStart(createdStream)
        self.stream = createdStream
    }

    public func setCaptureMode(_ enabled: Bool) {
        guard isCaptureMode != enabled else { return }
        isCaptureMode = enabled

        capturePollingTask?.cancel()
        capturePollingTask = nil

        if enabled {
            capturePollingTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self, self.isCaptureMode else { break }
                    self.onDatabaseChange()
                }
            }
        }
    }

    public func stop() {
        isCaptureMode = false
        debounceTask?.cancel()
        debounceTask = nil
        capturePollingTask?.cancel()
        capturePollingTask = nil
        stopStream()
        watchedDirectoryPath = nil
    }

    private func scheduleDebouncedChange() {
        debounceTask?.cancel()
        let delay: Duration = isCaptureMode ? .milliseconds(200) : .milliseconds(1500)
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.onDatabaseChange()
        }
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
