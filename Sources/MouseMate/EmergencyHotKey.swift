import Carbon
import MouseCore

/// 非常停止キー ⌃⌥⌘ + .（ピリオド）。macOS のホットキーの仕組みを使うので、追加の許可はいらない。
final class EmergencyHotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    func register() {
        // ピリオドのキーは今のキーボード配列から探す（見つからなければ米国配列の 47）
        let code = KeyboardLayout.stroke([(".", false)], fallback: KeyStroke(keyCode: 47, shift: false)).keyCode
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            Unmanaged<EmergencyHotKey>.fromOpaque(userData).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x4D4D_5354), id: 1) // 'MMST'
        RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey | cmdKey), id,
                            GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
    }
}
