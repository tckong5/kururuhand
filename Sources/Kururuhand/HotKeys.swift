import Carbon.HIToolbox

/// Global shortcuts (Carbon RegisterEventHotKey) that work in any app
final class HotKeys {
    private var refs: [EventHotKeyRef?] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return noErr }
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let me = Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue()
            me.actions[hk.id]?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func clear() {
        for r in refs { if let r { UnregisterEventHotKey(r) } }
        refs = []
        actions = [:]
    }

    /// keyCode such as kVK_ANSI_S; modifiers such as controlKey | optionKey. false = another app has it
    @discardableResult
    func add(_ keyCode: Int, _ modifiers: Int, _ action: @escaping () -> Void) -> Bool {
        let id = UInt32(actions.count + 1)
        actions[id] = action
        var ref: EventHotKeyRef?
        let ok = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers),
                            EventHotKeyID(signature: OSType(0x41434C4B), id: id), // 'ACLK'
                            GetApplicationEventTarget(), 0, &ref) == noErr
        refs.append(ref)
        return ok
    }
}
