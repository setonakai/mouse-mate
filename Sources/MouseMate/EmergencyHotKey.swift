import Carbon
import MouseCore

/// 非常停止キー ⌃⌥⌘S を macOS のホットキーとして登録する。
/// （イベントタップでも同じキーを見張るので、こちらが登録できなかったときでも止められる）
final class EmergencyHotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private(set) var isRegistered = false

    init(action: @escaping () -> Void) {
        self.action = action
    }

    /// 今のキーボード配列で「s」を打つキー（見つからなければ 1）
    static var stopKeyCode: UInt16 {
        KeyboardLayout.stroke([("s", false)], fallback: KeyStroke(keyCode: EmergencyStop.keyCode, shift: false)).keyCode
    }

    func register() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let hk = Unmanaged<EmergencyHotKey>.fromOpaque(userData).takeUnretainedValue()
            // ハンドラの中で登録解除や終了をしないよう、処理は次の周回に回す
            DispatchQueue.main.async { hk.action() }
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x4D4D_5354), id: 1) // 'MMST'
        let regStatus = RegisterEventHotKey(UInt32(Self.stopKeyCode), UInt32(controlKey | optionKey | cmdKey), id,
                                            GetApplicationEventTarget(), 0, &ref)
        isRegistered = installStatus == noErr && regStatus == noErr
        if !isRegistered {
            NSLog("MouseMate: 非常停止キーの登録に失敗 install=\(installStatus) register=\(regStatus)")
        }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
        isRegistered = false
    }
}
