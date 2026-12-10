import Carbon
import Foundation

public enum HotkeyAction: Equatable, Hashable, Sendable {
    case toggleWindow
    case newChat
    case newTemporaryChat
    case hotkeySlot(UUID)
}

@MainActor
public final class GlobalHotkeyManager {
    private static let signature: OSType = 0x43535452 // 'CSTR'
    private static weak var current: GlobalHotkeyManager?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var actionByID: [UInt32: HotkeyAction] = [:]
    private var lastRegisteredBindings: [(action: HotkeyAction, binding: HotkeyBinding)] = []
    private var nextHotkeyID: UInt32 = 1
    private var isSuspended = false

    public var onTrigger: (@MainActor (HotkeyAction) -> Void)?

    public init() {
        Self.current = self
        installEventHandler()
    }

    @discardableResult
    public func registerAll(_ bindings: [(action: HotkeyAction, binding: HotkeyBinding)]) -> Set<HotkeyAction> {
        lastRegisteredBindings = bindings
        if isSuspended {
            return []
        }
        return applyRegistrations(bindings)
    }

    public func suspendAll() {
        guard !isSuspended else { return }
        isSuspended = true
        unregisterAll()
    }

    @discardableResult
    public func resumeAll() -> Set<HotkeyAction> {
        guard isSuspended else { return [] }
        isSuspended = false
        return applyRegistrations(lastRegisteredBindings)
    }

    public func teardown() {
        unregisterAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        if Self.current === self {
            Self.current = nil
        }
    }

    private func applyRegistrations(_ bindings: [(action: HotkeyAction, binding: HotkeyBinding)]) -> Set<HotkeyAction> {
        unregisterAll()
        var failedActions = Set<HotkeyAction>()

        for item in bindings {
            let currentID = nextHotkeyID
            nextHotkeyID &+= 1
            if nextHotkeyID == 0 { nextHotkeyID = 1 }

            let hotKeyID = EventHotKeyID(signature: Self.signature, id: currentID)
            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                item.binding.keyCode,
                item.binding.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )

            if status == noErr, let hotKeyRef {
                hotKeyRefs[currentID] = hotKeyRef
                actionByID[currentID] = item.action
            } else {
                failedActions.insert(item.action)
            }
        }

        return failedActions
    }

    private func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionByID.removeAll()
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ -> OSStatus in
            guard let eventRef else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == GlobalHotkeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }

            let capturedID = hotKeyID.id
            Task { @MainActor in
                GlobalHotkeyManager.current?.handleHotKey(id: capturedID)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        guard !isSuspended, let action = actionByID[id] else { return }
        onTrigger?(action)
    }
}
