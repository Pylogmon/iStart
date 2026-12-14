import Carbon.HIToolbox
import Foundation

/// Manages global Carbon keyboard shortcut registration without relying on global mutable state.
@MainActor
final class HotKeyService {
    private static let signature: OSType = {
        OSType(
            UInt32(UInt8(ascii: "i")) << 24 |
            UInt32(UInt8(ascii: "S")) << 16 |
            UInt32(UInt8(ascii: "t")) << 8 |
            UInt32(UInt8(ascii: "r"))
        )
    }()
    private static let hotKeyNumericID: UInt32 = 1

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void

    init(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
    }

    @discardableResult
    func register(_ hotKey: HotKey) -> HotKeyRegistrationStatus {
        installHandlerIfNeeded()
        unregister()

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyNumericID)
        let status = RegisterEventHotKey(
            UInt32(hotKey.keyCode),
            UInt32(hotKey.carbonModifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        return status == noErr ? .registered : .failed(status)
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    func tearDown() {
        unregister()

        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handler: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }

            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )

            if status == noErr,
               hotKeyID.signature == HotKeyService.signature,
               hotKeyID.id == HotKeyService.hotKeyNumericID {
                let service = Unmanaged<HotKeyService>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    service.handleTrigger()
                }
            }

            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
    }

    private func handleTrigger() {
        onTrigger()
    }
}
