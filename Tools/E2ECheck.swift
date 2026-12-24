// E2ECheck: アプリ本体を「動作確認モード」で起動し、作り物のマウスイベントを送って、
// アプリが期待どおりにキーやイベントを出すかを確かめる。
// 使い方: swiftc Tools/E2ECheck.swift -o /tmp/E2ECheck && /tmp/E2ECheck build/MouseMate.app
// ※ アプリを実際に起動し、本物のマウス入力を受け取るプロセスが動く。Mac の持ち主が自分で実行するときだけ使うこと。
// 必要な許可: 実行するターミナルに「アクセシビリティ」と「入力監視」。
// 安全のため、使うショートカットは普段使わない ⌃⌥⇧F17〜F19 で、送られたキーやイベントはここで止めてアプリには届けない。
import AppKit
import Carbon
import CoreGraphics

setvbuf(stdout, nil, _IOLBF, 0)
let appMarker: Int64 = 0x4D56_4201
let testMarker: Int64 = 0x7E57
let suite = "io.github.setonakai.MouseMate.test"
let mods: UInt64 = 0x20000 | 0x40000 | 0x80000 // ⇧⌃⌥

// --- 設定を書く ---
func sc(_ code: Int, _ label: String) -> [String: Any] { ["keyCode": code, "modifiers": mods, "keyLabel": label] }
let config: [String: Any] = [
    "enabled": true,
    "buttons": [
        ["buttonNumber": 3, "actions": [String: Any]()],
        ["buttonNumber": 4, "actions": ["click": ["kind": "shortcut", "shortcut": sc(80, "F19"), "holdWhilePressed": true]]],
        ["buttonNumber": 5, "actions": ["click": ["kind": "shortcut", "shortcut": sc(79, "F18"), "holdWhilePressed": false]]],
        ["buttonNumber": 7, "actions": ["click": ["kind": "back", "holdWhilePressed": false]]],
        ["buttonNumber": 6, "actions": ["dragRight": ["kind": "shortcut", "shortcut": sc(64, "F17"), "holdWhilePressed": false]]],
    ],
    "scroll": ["reverseVertical": true],
    "maxHoldDuration": 1.0,
]
let data = try! JSONSerialization.data(withJSONObject: config)
UserDefaults(suiteName: suite)!.set(data, forKey: "config.v1")
UserDefaults(suiteName: suite)!.synchronize()

// --- 結果を記録するタップ（いちばん後ろに付けるので、アプリが書き換えた後の姿が見える） ---
struct Seen { let type: CGEventType; let key: Int64; let button: Int64; let flags: UInt64; let scroll: Int64; let marker: Int64; var hscroll: Int64 = 0 }
var seen: [Seen] = []
let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .otherMouseDown, .otherMouseUp, .scrollWheel,
                            .mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged]
/// 確認中に本物のマウス操作（作り物でないイベント）があった回数。ボタンを押したまま動かす判定などが狂うため記録する。
var realInput = 0
let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                  eventsOfInterest: mask, callback: { _, type, e, _ in
    let m = e.getIntegerValueField(.eventSourceUserData)
    guard m == appMarker || m == testMarker else {
        if [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .otherMouseDown].contains(type) { realInput += 1 }
        return Unmanaged.passUnretained(e)
    }
    seen.append(Seen(type: type, key: e.getIntegerValueField(.keyboardEventKeycode),
                     button: e.getIntegerValueField(.mouseEventButtonNumber), flags: e.flags.rawValue,
                     scroll: e.getIntegerValueField(.scrollWheelEventDeltaAxis1), marker: m,
                     hscroll: e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)))
    return nil // テスト用のイベントはどのアプリにも届けない
}, userInfo: nil) else { print("タップを作れません（許可を確認）"); exit(2) }
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

func pump(_ s: Double) { CFRunLoopRunInMode(.defaultMode, s, false) }

// --- アプリを動作確認モードで起動 ---
let appPath = CommandLine.arguments.dropFirst().first ?? "build/MouseMate.app"
let proc = Process()
proc.executableURL = URL(fileURLWithPath: appPath + "/Contents/MacOS/MouseMate")
proc.environment = ProcessInfo.processInfo.environment.merging(["MVB_TEST_MODE": "1"]) { $1 }
try! proc.run()
pump(2.0)

let loc = CGEvent(source: nil)!.location
func mouse(_ button: Int, _ down: Bool) {
    let e = CGEvent(mouseEventSource: nil, mouseType: down ? .otherMouseDown : .otherMouseUp,
                    mouseCursorPosition: loc, mouseButton: CGMouseButton(rawValue: UInt32(button - 1))!)!
    e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button - 1))
    e.setIntegerValueField(.eventSourceUserData, value: testMarker)
    e.post(tap: .cgSessionEventTap)
}
func drag(_ button: Int, dx: Int64) {
    let e = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDragged,
                    mouseCursorPosition: loc, mouseButton: CGMouseButton(rawValue: UInt32(button - 1))!)!
    e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button - 1))
    e.setIntegerValueField(.mouseEventDeltaX, value: dx)
    e.setIntegerValueField(.eventSourceUserData, value: testMarker)
    e.post(tap: .cgSessionEventTap)
}

var failures = 0
func check(_ name: String, _ ok: Bool) {
    if ok {
        print("✔ \(name)")
    } else if realInput > 0 {
        print("✘ \(name)（⚠ 確認中に本物のマウス操作が \(realInput) 回ありました。マウスに触らずにもう一度試してください）")
    } else {
        print("✘ \(name)")
    }
    realInput = 0
    if !ok { failures += 1 }
}
/// 今のキーボード配列で、その文字を（⇧ なしで）打つキー番号
func keyCode(for ch: String, shift: Bool = false) -> Int64? {
    guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
          let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
    return data.withUnsafeBytes { raw -> Int64? in
        let layout = raw.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self)
        let pad: Set<UInt16> = [65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        for code in UInt16(0)..<128 where !pad.contains(code) {
            var dead: UInt32 = 0, len = 0
            var chars = [UniChar](repeating: 0, count: 4)
            UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) : 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            if String(utf16CodeUnits: chars, count: len) == ch { return Int64(code) }
        }
        return nil
    }
}

func keys(_ code: Int64, _ type: CGEventType) -> [Seen] { seen.filter { $0.marker == appMarker && $0.type == type && $0.key == code } }

// 1. 中ボタン（割り当て無し）はそのまま通る
seen.removeAll(); mouse(3, true); mouse(3, false); pump(0.3)
check("割り当ての無い中ボタンはそのまま届く",
      seen.contains { $0.type == .otherMouseDown && $0.button == 2 && $0.marker == testMarker }
      && seen.contains { $0.type == .otherMouseUp && $0.button == 2 && $0.marker == testMarker })

// 2. ボタン4: 押している間 ⌃⌥⇧F19 を押し続ける
seen.removeAll(); mouse(4, true); pump(0.5)
let downs = keys(80, .keyDown)
check("ボタン4を押すと F19 が押される（修飾キー付き）", downs.count == 1 && downs[0].flags & mods == mods)
check("ボタン4を押している間は F19 は離されない", keys(80, .keyUp).isEmpty)
check("ボタン4の元のイベントは止められる", !seen.contains { $0.marker == testMarker && $0.button == 3 })
mouse(4, false); pump(0.3)
check("ボタン4を離すと F19 も離される", keys(80, .keyUp).count == 1)
check("修飾キーも押して離される", keys(56, .flagsChanged).count == 2 && keys(58, .flagsChanged).count == 2 && keys(59, .flagsChanged).count == 2)

// 2b. 押し続けの安全装置: 最長時間（ここでは 1 秒）を過ぎたら自動で離す
seen.removeAll(); mouse(4, true); pump(1.5)
check("押し続けが最長時間を過ぎると自動で F19 を離す", keys(80, .keyDown).count == 1 && keys(80, .keyUp).count == 1)
mouse(4, false); pump(0.3)
check("その後ボタンを離しても二重に離さない", keys(80, .keyUp).count == 1)

// 2c. 画面ロックなど（確認用の通知で代用）で全部離す
seen.removeAll(); mouse(4, true); pump(0.3)
DistributedNotificationCenter.default().postNotificationName(Notification.Name("io.github.setonakai.MouseMate.test.release"), object: nil, userInfo: nil, deliverImmediately: true)
pump(0.5)
check("画面ロック・スリープなどの通知で押し続けのキーを離す", keys(80, .keyUp).count == 1)
mouse(4, false); pump(0.3)
check("その後ボタンを離しても二重に離さない（ロック後）", keys(80, .keyUp).count == 1)

// 2d. 戻る: 今のキーボード配列で「[」を打つキーに ⌘ を付けて送る
seen.removeAll(); mouse(7, true); mouse(7, false); pump(0.5)
let bracket = keyCode(for: "[") ?? keyCode(for: "[", shift: true) ?? -1
let backDown = seen.filter { $0.marker == appMarker && $0.type == .keyDown }
check("戻るで ⌘[ を送る（このキーボード配列での「[」= キー \(bracket)）",
      backDown.count == 1 && backDown[0].key == bracket && backDown[0].flags & 0x100000 != 0)

// 3. ボタン5: クリックで ⌃⌥⇧F18 を 1 回
seen.removeAll(); mouse(5, true); mouse(5, false); pump(0.5)
check("ボタン5のクリックで F18 を 1 回押して離す", keys(79, .keyDown).count == 1 && keys(79, .keyUp).count == 1)
check("ボタン5の元のイベントは止められる", !seen.contains { $0.marker == testMarker && $0.button == 4 })

// 4. ボタン6: 押したまま右へ動かすと ⌃⌥⇧F17
seen.removeAll(); mouse(6, true); pump(0.05)
for _ in 0..<5 { drag(6, dx: 15); pump(0.02) }
mouse(6, false); pump(0.5)
check("ボタン6を押したまま右へ動かすと F17", keys(64, .keyDown).count == 1)
check("ジェスチャーの後はクリックとして送り直さない", !seen.contains { $0.type == .otherMouseDown && $0.button == 5 })

// 5. ボタン6: 動かさずに離すと、元のクリックを送り直す
seen.removeAll(); mouse(6, true); mouse(6, false); pump(0.5)
check("ボタン6を動かさずに離すと元のクリックを送り直す",
      seen.contains { $0.type == .otherMouseDown && $0.button == 5 && $0.marker == appMarker }
      && seen.contains { $0.type == .otherMouseUp && $0.button == 5 && $0.marker == appMarker })

// 6. スクロールの向きを逆にする（マウスのホイール）
seen.removeAll()
let s = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0)!
s.setIntegerValueField(.eventSourceUserData, value: testMarker)
s.post(tap: .cgSessionEventTap)
pump(0.3)
check("ホイールの上下が逆になる（3 → -3）", seen.contains { $0.type == .scrollWheel && $0.scroll == -3 })

// 7. トラックパッド相当（連続値）は変えない
seen.removeAll()
let t = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0)!
t.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
t.setIntegerValueField(.eventSourceUserData, value: testMarker)
t.post(tap: .cgSessionEventTap)
pump(0.3)
check("トラックパッドのスクロールはそのまま", seen.contains { $0.type == .scrollWheel && $0.scroll > 0 })

proc.terminate()
pump(0.5)

// --- 2 回目: なめらかスクロール・拡大縮小・横スクロール ---
let config2: [String: Any] = [
    "enabled": true,
    "scroll": ["smoothEnabled": true, "speed": 1.0, "smoothness": 0.5,
               "zoomEnabled": true, "zoomModifier": 0x100000, // ⌘
               "horizontalEnabled": true, "horizontalModifier": 0x20000], // ⇧
]
UserDefaults(suiteName: suite)!.set(try! JSONSerialization.data(withJSONObject: config2), forKey: "config.v1")
UserDefaults(suiteName: suite)!.synchronize()
let proc2 = Process()
proc2.executableURL = proc.executableURL
proc2.environment = proc.environment
try! proc2.run()
pump(2.0)

func wheel(_ amount: Int32, flags: CGEventFlags = []) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0)!
    e.flags = flags
    e.setIntegerValueField(.eventSourceUserData, value: testMarker)
    e.post(tap: .cgSessionEventTap)
}

seen.removeAll(); wheel(1); pump(0.8)
let smooth = seen.filter { $0.type == .scrollWheel }
check("なめらかスクロール: 元のイベントは止めて、細かく分けて送る（\(smooth.count) 回）",
      !smooth.contains { $0.marker == testMarker } && smooth.filter { $0.marker == appMarker }.count >= 5)

seen.removeAll(); wheel(1, flags: .maskCommand); pump(0.3)
let zoomInKey = keyCode(for: "+") ?? keyCode(for: "=") ?? keyCode(for: "+", shift: true) ?? -1
check("⌘＋ホイール上で ⌘+（拡大。このキーボード配列ではキー \(zoomInKey)）", keys(zoomInKey, .keyDown).count == 1 && !seen.contains { $0.type == .scrollWheel })
check("拡大では ⌘ キー自体の押し・離しを合成しない", keys(55, .flagsChanged).isEmpty)
seen.removeAll(); pump(0.1); wheel(-1, flags: .maskCommand); pump(0.3)
check("⌘＋ホイール下で ⌘-（縮小）", keys(keyCode(for: "-") ?? 27, .keyDown).count == 1 && keys(55, .flagsChanged).isEmpty)

seen.removeAll(); wheel(1, flags: .maskShift); pump(0.8)
let horizontal = seen.filter { $0.type == .scrollWheel && $0.marker == appMarker }.reduce(0) { $0 + Int($1.hscroll) }
check("⇧＋ホイールで横スクロール（横に \(horizontal) ピクセル）", horizontal > 20)

proc2.terminate()
pump(0.5)

// --- 3 回目: 観察モード（何も変えず、本番ならすることを表示するだけ） ---
UserDefaults(suiteName: suite)!.set(data, forKey: "config.v1")   // 1 回目と同じ割り当て
UserDefaults(suiteName: suite)!.synchronize()
func launch(_ args: [String], env: [String: String] = [:]) -> (Process, Pipe) {
    let p = Process()
    p.executableURL = proc.executableURL
    p.arguments = args
    p.environment = proc.environment!.merging(env) { $1 }
    let out = Pipe()
    p.standardOutput = out
    try! p.run()
    pump(2.0)
    return (p, out)
}
func readAll(_ pipe: Pipe) -> String {
    String(data: pipe.fileHandleForReading.availableData, encoding: .utf8) ?? ""
}

let (obs, obsOut) = launch(["--observe"])
seen.removeAll()
mouse(4, true); pump(0.3); mouse(4, false); pump(0.3)
mouse(3, true); mouse(3, false); pump(0.3)
wheel(3); pump(0.5)
obs.terminate(); pump(0.5)
let obsText = readAll(obsOut)
check("観察モード: キーやクリックを一切送らない", !seen.contains { $0.marker == appMarker })
check("観察モード: 割り当てたボタンの元のイベントを止めない",
      seen.contains { $0.type == .otherMouseDown && $0.button == 3 && $0.marker == testMarker }
      && seen.contains { $0.type == .otherMouseUp && $0.button == 3 && $0.marker == testMarker })
check("観察モード: スクロールを書き換えない（3 のまま）", seen.contains { $0.type == .scrollWheel && $0.scroll == 3 })
check("観察モード: 「⌃⌥⇧F19 を押し続ける」予定を表示", obsText.contains("F19 を押し続ける"))
check("観察モード: 「離す」予定を表示", obsText.contains("F19 を離す"))
check("観察モード: 割り当てなしの中ボタンも表示", obsText.contains("中ボタン（ホイール押し込み）を押した → 割り当てなし"))
check("観察モード: スクロールの予定を表示", obsText.contains("ホイール → 向きを変えて送る"))

// --- 4 回目: お試しモードの時間切れ（ここでは 2.5 秒）で、押し続けのキーを離して終わる ---
// 押し続けの安全装置（1 回目の設定では 1 秒）が先に働くと、時間切れ・非常停止で離したのかが区別できない。
// そのため、ここからは安全装置を 60 秒にして確かめる。
var config3 = config
config3["maxHoldDuration"] = 60.0
UserDefaults(suiteName: suite)!.set(try! JSONSerialization.data(withJSONObject: config3), forKey: "config.v1")
UserDefaults(suiteName: suite)!.synchronize()
let (trial, _) = launch(["--trial"], env: ["MVB_TRIAL_SECONDS": "2.5"])
seen.removeAll()
mouse(4, true); pump(0.3)
check("お試しモード: 本番と同じく F19 を押す", keys(80, .keyDown).count == 1)
pump(3.0)
check("お試しモード: 時間切れで F19 を離す", keys(80, .keyUp).count == 1)
check("お試しモード: 時間切れで終了する", !trial.isRunning)
mouse(4, false); pump(0.3)
if trial.isRunning { trial.terminate() }

// --- 5 回目: 非常停止キー ⌃⌥⌘S ---
let (trial2, _) = launch(["--trial"])
seen.removeAll()
mouse(4, true); pump(0.3)
let sKey = CGKeyCode(keyCode(for: "s") ?? 1)
for down in [true, false] {
    let k = CGEvent(keyboardEventSource: nil, virtualKey: sKey, keyDown: down)!
    k.flags = [.maskControl, .maskAlternate, .maskCommand]
    k.post(tap: .cghidEventTap)
    pump(0.1)
}
pump(1.0)
check("非常停止キー ⌃⌥⌘S で F19 を離す", keys(80, .keyUp).count == 1)
check("非常停止キー ⌃⌥⌘S で終了する", !trial2.isRunning)
mouse(4, false); pump(0.3)
if trial2.isRunning { trial2.terminate() }
UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
print(failures == 0 ? "すべて成功" : "失敗: \(failures) 件")
exit(failures == 0 ? 0 : 1)
