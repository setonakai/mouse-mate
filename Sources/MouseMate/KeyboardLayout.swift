import Carbon
import MouseCore

/// 今のキーボード配列（入力ソース＋キーボードの種類。日本語配列 JIS も含む）で、各キーが打つ文字を調べる。
enum KeyboardLayout {
    static func currentTable() -> [UInt16: (plain: String, shifted: String)] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        let kbdType = UInt32(LMGetKbdType())
        var table: [UInt16: (plain: String, shifted: String)] = [:]
        data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            func translate(_ code: UInt16, _ modifiers: UInt32) -> String {
                var deadKeys: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, kbdType,
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys,
                                            chars.count, &length, &chars)
                guard status == noErr, length > 0 else { return "" }
                return String(utf16CodeUnits: chars, count: length)
            }
            for code in UInt16(0)..<128 {
                table[code] = (translate(code, 0), translate(code, UInt32(shiftKey >> 8) & 0xFF))
            }
        }
        return table
    }

    /// 見つからないときは米国配列のキー番号を使う。
    static func stroke(_ candidates: [(character: String, allowShift: Bool)], fallback: KeyStroke) -> KeyStroke {
        KeyResolver.find(candidates, in: currentTable()) ?? fallback
    }
}
