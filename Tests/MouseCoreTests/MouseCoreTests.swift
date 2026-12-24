import Foundation
import Testing
@testable import MouseCore

private let cmdSlash = Shortcut(keyCode: 44, modifiers: .command, keyLabel: "/")

private func machine(_ actions: [Trigger: ActionConfig]) -> ButtonStateMachine {
    ButtonStateMachine(config: ButtonConfig(buttonNumber: 4, actions: actions))
}

@Test func noActionsMeansPassthrough() {
    let m = machine([:])
    #expect(m.config.hasAnyAction == false)
    _ = m.down()
    #expect(m.up() == [.cancelTimer, .passthroughClick])
}

@Test func holdShortcutPressesWhileHeld() {
    let m = machine([.click: ActionConfig(kind: .shortcut, shortcut: cmdSlash, holdWhilePressed: true)])
    #expect(m.down() == [.holdBegin, .scheduleTimer(60)])
    #expect(m.down() == [])            // 重複した「押した」は無視
    #expect(m.drag(dx: 500, dy: 0) == [])
    #expect(m.up() == [.cancelTimer, .holdEnd])
    #expect(m.state == .idle)
}

@Test func holdIsReleasedAfterMaxDuration() {
    let m = ButtonStateMachine(
        config: ButtonConfig(buttonNumber: 4, actions: [.click: ActionConfig(kind: .shortcut, shortcut: cmdSlash, holdWhilePressed: true)]),
        maxHoldDuration: 5)
    #expect(m.down() == [.holdBegin, .scheduleTimer(5)])
    #expect(m.timerFired() == [.holdEnd])   // 長すぎたので自動で離す
    #expect(m.up() == [])                   // ボタンを離しても二重には離さない
    #expect(m.state == .idle)
    #expect(m.down() == [.holdBegin, .scheduleTimer(5)])  // 次はまた使える
}

@Test func resetWhileHoldingReleases() {
    let m = machine([.click: ActionConfig(kind: .shortcut, shortcut: cmdSlash, holdWhilePressed: true)])
    _ = m.down()
    #expect(m.reset() == [.holdEnd, .cancelTimer])
    #expect(m.up() == [])
}

@Test func permissionPolicy() {
    typealias P = PermissionPolicy
    // 全部ある・止まっている → 動かす
    #expect(P.commands(accessibility: true, inputMonitoring: true, tapRunning: false, hidRunning: false) == [.startTap, .startHID])
    // 全部ある・動いている → 何もしない
    #expect(P.commands(accessibility: true, inputMonitoring: true, tapRunning: true, hidRunning: true) == [])
    // アクセシビリティが外された → 全部離してから両方止める
    #expect(P.commands(accessibility: false, inputMonitoring: true, tapRunning: true, hidRunning: true) == [.releaseAll, .stopHID, .stopTap])
    // 入力監視だけ外された → 全部離して HID だけ止める（通常イベント方式に切り替え）
    #expect(P.commands(accessibility: true, inputMonitoring: false, tapRunning: true, hidRunning: true) == [.releaseAll, .stopHID])
    // 入力監視が無いまま → 何もしない（通常イベント方式で動く）
    #expect(P.commands(accessibility: true, inputMonitoring: false, tapRunning: true, hidRunning: false) == [])
    // どちらも無い・止まっている → 何もしない
    #expect(P.commands(accessibility: false, inputMonitoring: false, tapRunning: false, hidRunning: false) == [])
}

// 米国配列（ABC）と日本語配列（JIS）の一部。キー番号 → (そのまま, ⇧)
private let usTable: [UInt16: (plain: String, shifted: String)] = [
    24: ("=", "+"), 27: ("-", "_"), 30: ("]", "}"), 33: ("[", "{"), 41: (";", ":"), 42: ("\\", "|"), 69: ("+", "+"),
]
private let jisTable: [UInt16: (plain: String, shifted: String)] = [
    24: ("^", "~"), 27: ("-", "="), 30: ("[", "{"), 33: ("@", "`"), 41: (";", "+"), 42: ("]", "}"), 39: (":", "*"), 69: ("+", "+"),
]

@Test func keyResolverUS() {
    #expect(KeyResolver.find(KeyResolver.backCandidates, in: usTable) == KeyStroke(keyCode: 33, shift: false))
    #expect(KeyResolver.find(KeyResolver.forwardCandidates, in: usTable) == KeyStroke(keyCode: 30, shift: false))
    #expect(KeyResolver.find(KeyResolver.zoomInCandidates, in: usTable) == KeyStroke(keyCode: 24, shift: false)) // ⌘=（テンキーの + は選ばない）
    #expect(KeyResolver.find(KeyResolver.zoomOutCandidates, in: usTable) == KeyStroke(keyCode: 27, shift: false))
}

@Test func keyResolverJIS() {
    #expect(KeyResolver.find(KeyResolver.backCandidates, in: jisTable) == KeyStroke(keyCode: 30, shift: false))
    #expect(KeyResolver.find(KeyResolver.forwardCandidates, in: jisTable) == KeyStroke(keyCode: 42, shift: false))
    #expect(KeyResolver.find(KeyResolver.zoomInCandidates, in: jisTable) == KeyStroke(keyCode: 41, shift: true))  // ⌘⇧; = ⌘+
    #expect(KeyResolver.find(KeyResolver.zoomOutCandidates, in: jisTable) == KeyStroke(keyCode: 27, shift: false))
}

@Test func keyResolverMissing() {
    #expect(KeyResolver.find([("€", true)], in: usTable) == nil)
}

@Test func holdWithoutShortcutIsNotUsable() {
    let m = machine([.click: ActionConfig(kind: .shortcut, shortcut: nil, holdWhilePressed: true)])
    #expect(m.config.hasAnyAction == false)
}

@Test func singleClickFiresOnRelease() {
    let m = machine([.click: ActionConfig(kind: .back)])
    #expect(m.down() == [.cancelTimer])
    #expect(m.up() == [.cancelTimer, .perform(.click)])
}

@Test func doubleClick() {
    let m = machine([.click: ActionConfig(kind: .back), .doubleClick: ActionConfig(kind: .missionControl)])
    _ = m.down()
    #expect(m.up() == [.scheduleTimer(0.3)])
    #expect(m.down() == [.cancelTimer])
    #expect(m.up() == [.perform(.doubleClick)])
}

@Test func doubleClickTimeoutFallsBackToClick() {
    let m = machine([.click: ActionConfig(kind: .back), .doubleClick: ActionConfig(kind: .missionControl)])
    _ = m.down()
    _ = m.up()
    #expect(m.timerFired() == [.perform(.click)])
    #expect(m.state == .idle)
}

@Test func doubleClickWithoutClickPassesThroughSingle() {
    let m = machine([.doubleClick: ActionConfig(kind: .missionControl)])
    _ = m.down()
    _ = m.up()
    #expect(m.timerFired() == [.passthroughClick])
}

@Test func longPress() {
    let m = machine([.click: ActionConfig(kind: .back), .longPress: ActionConfig(kind: .showDesktop)])
    #expect(m.down() == [.scheduleTimer(0.45)])
    #expect(m.timerFired() == [.perform(.longPress)])
    #expect(m.up() == [])
}

@Test func shortPressBeforeLongPress() {
    let m = machine([.click: ActionConfig(kind: .back), .longPress: ActionConfig(kind: .showDesktop)])
    _ = m.down()
    #expect(m.up() == [.cancelTimer, .perform(.click)])
    #expect(m.timerFired() == [])
}

@Test func gestures() {
    let m = machine([.dragUp: ActionConfig(kind: .missionControl), .dragLeft: ActionConfig(kind: .spaceLeft)])
    _ = m.down()
    #expect(m.drag(dx: 0, dy: -20) == [])
    #expect(m.drag(dx: 0, dy: -25) == [.cancelTimer, .perform(.dragUp)])
    #expect(m.drag(dx: 0, dy: -100) == [])   // 1 回押すごとに 1 回だけ
    #expect(m.up() == [])

    _ = m.down()
    #expect(m.drag(dx: -50, dy: 10) == [.cancelTimer, .perform(.dragLeft)])
    _ = m.up()

    _ = m.down()
    #expect(m.drag(dx: 60, dy: 0) == [.cancelTimer])  // 右は未設定: 何もしない（クリックにもならない）
    #expect(m.up() == [])
}

@Test func configRoundTripAndOldFiles() throws {
    var c = AppConfig()
    c.buttons[1].actions[.click] = ActionConfig(kind: .shortcut, shortcut: cmdSlash, holdWhilePressed: true)
    c.scroll.smoothEnabled = true
    let data = try JSONEncoder().encode(c)
    let back = try JSONDecoder().decode(AppConfig.self, from: data)
    #expect(back == c)

    let old = try JSONDecoder().decode(AppConfig.self, from: Data("{\"enabled\":false}".utf8))
    #expect(old.enabled == false)
    #expect(old.maxHoldDuration == 60)
    #expect(old.buttons.map(\.buttonNumber) == [3, 4, 5])
}

@Test func scrollDecisions() {
    var s = ScrollConfig()
    #expect(ScrollLogic.decide(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, config: s) == .pass)

    s.reverseVertical = true
    #expect(ScrollLogic.decide(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, config: s) == .modify(vertical: -1, horizontal: 0))
    // トラックパッドには効かない
    #expect(ScrollLogic.decide(vertical: 1, horizontal: 0, flags: 0, isContinuous: true, config: s) == .pass)

    s.horizontalEnabled = true
    s.horizontalModifier = .shift
    #expect(ScrollLogic.decide(vertical: 2, horizontal: 0, flags: ModifierSet.shift.rawValue, isContinuous: false, config: s) == .modify(vertical: 0, horizontal: -2))

    s.zoomEnabled = true
    s.zoomModifier = .command
    #expect(ScrollLogic.decide(vertical: 1, horizontal: 0, flags: ModifierSet.command.rawValue | 0x100, isContinuous: false, config: s) == .zoom(1))
    #expect(ScrollLogic.decide(vertical: -3, horizontal: 0, flags: ModifierSet.command.rawValue, isContinuous: false, config: s) == .zoom(-1))
    // ⌘⇧ は ⌘ と別扱い
    #expect(ScrollLogic.decide(vertical: 1, horizontal: 0, flags: ModifierSet([.command, .shift]).rawValue, isContinuous: false, config: s) == .modify(vertical: -1, horizontal: 0))

    s.smoothEnabled = true
    #expect(ScrollLogic.decide(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, config: s) == .smooth(vertical: -1, horizontal: 0))
}

@Test func smoothAnimatorDeliversWholeAmount() {
    var a = SmoothScrollAnimator()
    a.add(vertical: 1, horizontal: 0, at: 10, speed: 1)
    var total = 0
    var frames = 0
    while !a.isIdle && frames < 1000 {
        total += a.step(smoothness: 0.5).vertical
        frames += 1
    }
    #expect(frames < 1000)
    #expect(abs(total - Int(SmoothScrollAnimator.basePixelsPerLine)) <= 1)
}

@Test func smoothAnimatorDirectionChangeResets() {
    var a = SmoothScrollAnimator()
    a.add(vertical: 3, horizontal: 0, at: 10, speed: 1)
    a.add(vertical: -1, horizontal: 0, at: 11, speed: 1)
    #expect(a.remainingV < 0)
}

@Test func runModes() {
    #expect(RunMode.from(arguments: ["app"]) == .normal)
    #expect(RunMode.from(arguments: ["app", "--observe"]) == .observe)
    #expect(RunMode.from(arguments: ["app", "--trial"]) == .trial)
    // 観察モード: 読むだけ・アクセシビリティ不要・自動起動しない
    #expect(RunMode.observe.mayChangeEvents == false)
    #expect(RunMode.observe.needsAccessibility == false)
    #expect(RunMode.observe.mayRegisterLoginItem == false)
    // お試しモード: 本番と同じ動き・自動起動しない
    #expect(RunMode.trial.mayChangeEvents == true)
    #expect(RunMode.trial.needsAccessibility == true)
    #expect(RunMode.trial.mayRegisterLoginItem == false)
    #expect(RunMode.normal.mayRegisterLoginItem == true)
    #expect(RunMode.trialDuration == 600)
}

@Test func trialCountdownLabel() {
    #expect(TrialCountdown.label(remaining: 600) == "お試し中・残り 10 分")
    #expect(TrialCountdown.label(remaining: 541) == "お試し中・残り 10 分")
    #expect(TrialCountdown.label(remaining: 60) == "お試し中・残り 1 分")
    #expect(TrialCountdown.label(remaining: 59.2) == "お試し中・残り 60 秒")
    #expect(TrialCountdown.label(remaining: -3) == "お試し中・残り 0 秒")
}

@Test func observationTexts() {
    let side = ButtonConfig(buttonNumber: 5, actions: [
        .longPress: ActionConfig(kind: .missionControl),
        .click: ActionConfig(kind: .shortcut, shortcut: cmdSlash),
    ])
    #expect(ObservationText.describe(effect: .perform(.longPress), button: side)
            == "ボタン5（サイドボタン 奥）を長押し → Mission Control")
    #expect(ObservationText.describe(effect: .perform(.click), button: side)
            == "ボタン5（サイドボタン 奥）をクリック → ⌘/ を1回押す")
    #expect(ObservationText.describe(effect: .scheduleTimer(1), button: side) == nil)

    let hold = ButtonConfig(buttonNumber: 5, actions: [.click: ActionConfig(kind: .shortcut, shortcut: cmdSlash, holdWhilePressed: true)])
    #expect(ObservationText.describe(effect: .holdBegin, button: hold) == "ボタン5（サイドボタン 奥）を押した → ⌘/ を押し続ける（離すまで）")
    #expect(ObservationText.describe(effect: .holdEnd, button: hold)?.contains("⌘/ を離す") == true)
    #expect(ObservationText.describe(effect: .passthroughClick, button: hold)?.contains("元のクリックをそのまま送る") == true)
    #expect(ObservationText.unassigned(button: 3) == "中ボタン（ホイール押し込み）を押した → 割り当てなし（今までどおり）")

    #expect(ObservationText.describe(scroll: .pass) == nil)
    #expect(ObservationText.describe(scroll: .zoom(1)) == "修飾キー＋ホイール → 拡大（⌘+）")
    #expect(ObservationText.describe(scroll: .modify(vertical: -3, horizontal: 0)) == "ホイール → 向きを変えて送る（縦 -3・横 0）")
}

@Test func emergencyStopKey() {
    let ctrlOptCmd = ModifierSet([.control, .option, .command]).rawValue
    #expect(EmergencyStop.label == "⌃⌥⌘S")
    #expect(EmergencyStop.matches(keyCode: 1, flags: ctrlOptCmd))
    // 実際のイベントには Fn など別のビットも付く。修飾キー以外は無視する
    #expect(EmergencyStop.matches(keyCode: 1, flags: ctrlOptCmd | 0x800000 | 0x100))
    // 修飾キーが足りない・多い・別のキーなら反応しない
    #expect(!EmergencyStop.matches(keyCode: 1, flags: ModifierSet([.option, .command]).rawValue))  // ⌥⌘S（Finder のサイドバー）
    #expect(!EmergencyStop.matches(keyCode: 1, flags: ctrlOptCmd | ModifierSet.shift.rawValue))
    #expect(!EmergencyStop.matches(keyCode: 1, flags: 0))
    #expect(!EmergencyStop.matches(keyCode: 47, flags: ctrlOptCmd))  // ⌃⌥⌘.（コントラスト）では止めない
    // 配列によって S のキー番号が違うときは、そのキー番号で判定する
    #expect(EmergencyStop.matches(keyCode: 41, flags: ctrlOptCmd, stopKeyCode: 41))
    // macOS 標準の ⌃⌥⌘ ショートカット（8・.・,）とは重ならない
    #expect(!EmergencyStop.macOSControlOptionCommandKeys.contains(EmergencyStop.keyCode))
}
