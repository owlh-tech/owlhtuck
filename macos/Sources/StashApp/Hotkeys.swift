import AppKit
import Carbon.HIToolbox

/// Globala kortkommandon via Carbon. Fungerar utan att appen är aktiv.
final class Hotkeys {
    private var refs: [EventHotKeyRef?] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let self_ = Unmanaged<Hotkeys>.fromOpaque(userData!).takeUnretainedValue()
            self_.actions[hk.id]?()
            return noErr
        }, 1, &spec, me, &handler)
    }

    /// `mods` i Carbon-termer: cmdKey | optionKey | shiftKey | controlKey
    func bind(key: Int, mods: Int, _ action: @escaping () -> Void) {
        let id = UInt32(actions.count + 1)
        actions[id] = action
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x53544153 /* STAS */), id: id)
        RegisterEventHotKey(UInt32(key), UInt32(mods), hkID, GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }
}
