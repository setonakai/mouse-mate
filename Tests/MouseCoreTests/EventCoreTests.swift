import Foundation
import Testing
@testable import MouseCore

// MARK: - テスト用の出力先・タイマー・キーボード

/// EventCore から頼まれたことを記録するだけの出力先。
private final class RecordingOutput: EventOutput {
    enum Call: Equatable {
        case perform(ActionKind, Int)
        case send(KeyEvent)
        case click(Int)
        case zoom(Int)
        case smooth(Double, Double)
        case stopSmooth
    }
    var calls: [Call] = []

    func perform(_ action: ActionConfig, buttonNumber: Int) { calls.append(.perform(action.kind, buttonNumber)) }
    func send(_ key: KeyEvent) { calls.append(.send(key)) }
    func click(buttonNumber: Int) { calls.append(.click(buttonNumber)) }
    func zoom(_ direction: Int) { calls.append(.zoom(direction)) }
    func smoothScroll(vertical: Double, horizontal: Double, speed: Double, smoothness: Double, flags: UInt64) {
        calls.append(.smooth(vertical, horizontal))
    }
    func stopSmoothScroll() { calls.append(.stopSmooth) }

    /// 「止める」以外に何かを頼まれたか（イベントを変える・キーを送るなど）
    var changingCalls: [Call] { calls.filter { $0 != .stopSmooth } }
    var keyEvents: [KeyEvent] {
        calls.compactMap { if case .send(let k) = $0 { return k } else { return nil } }
    }
}

/// 手で進めるタイマー。
private final class ManualTimers {
    private var pending: [(id: Int, delay: TimeInterval, fire: () -> Void)] = []
    private var nextID = 0

    var scheduler: TimerScheduler {
        { [unowned self] delay, fire in
            let id = self.nextID
            self.nextID += 1
            self.pending.append((id, delay, fire))
            return { [weak self] in self?.pending.removeAll { $0.id == id } }
        }
    }

    var count: Int { pending.count }

    /// 今あるタイマーを全部（短い順に）発火させる
    func fireAll() {
        let now = pending.sorted { $0.delay < $1.delay }
        pending.removeAll()
        now.forEach { $0.fire() }
    }
}

/// 送られたキーイベントから、いま押されているキーを再現する（本物のキーボードの状態の代わり）。
private func pressedKeys(after events: [KeyEvent]) -> [UInt16: Int] {
    var pressed: [UInt16: Int] = [:]
    for e in events {
        pressed[e.keyCode, default: 0] += e.down ? 1 : -1
        if pressed[e.keyCode] == 0 { pressed[e.keyCode] = nil }
    }
    return pressed
}

private let allMods: ModifierSet = [.control, .option, .shift, .command]
private let ctrlOptCmd = ModifierSet([.control, .option, .command]).rawValue
private let f19AllMods = Shortcut(keyCode: 80, modifiers: allMods, keyLabel: "F19")   // ⌃⌥⇧⌘F19
private let cmdSlashKey = Shortcut(keyCode: 44, modifiers: .command, keyLabel: "/")   // ⌘/

/// いろいろな割り当てを入れた設定（観察・お試しの両方で使う）
private func richConfig() -> AppConfig {
    var c = AppConfig()
    c.buttons = [
        ButtonConfig(buttonNumber: 3),   // 割り当てなし
        ButtonConfig(buttonNumber: 4, actions: [.click: ActionConfig(kind: .shortcut, shortcut: f19AllMods, holdWhilePressed: true)]),
        ButtonConfig(buttonNumber: 5, actions: [
            .click: ActionConfig(kind: .back),
            .doubleClick: ActionConfig(kind: .missionControl),
            .longPress: ActionConfig(kind: .shortcut, shortcut: cmdSlashKey),
        ]),
        ButtonConfig(buttonNumber: 6, actions: [.dragRight: ActionConfig(kind: .spaceRight)]),
        ButtonConfig(buttonNumber: 7, actions: [.click: ActionConfig(kind: .shortcut, shortcut: cmdSlashKey, holdWhilePressed: true)]),
        ButtonConfig(buttonNumber: 8, actions: [.longPress: ActionConfig(kind: .showDesktop)]),
    ]
    c.scroll.smoothEnabled = false
    c.scroll.reverseVertical = true
    c.scroll.zoomEnabled = true
    c.scroll.zoomModifier = .command
    c.scroll.horizontalEnabled = true
    c.scroll.horizontalModifier = .shift
    return c
}

/// いろいろな操作をひととおり行い、イベントタップへの答えを全部集める。
private func exerciseEverything(_ core: EventCore, timers: ManualTimers) -> [TapVerdict] {
    var verdicts: [TapVerdict] = []
    for n in 3...8 { verdicts.append(core.buttonEventVerdict(n)) }
    // 押し続け
    core.button(4, down: true); core.button(7, down: true)
    verdicts.append(core.moved(dx: 3, dy: 3))
    core.button(4, down: false); core.button(7, down: false)
    // クリック・ダブルクリック・長押し
    core.button(5, down: true); core.button(5, down: false); timers.fireAll()          // クリック
    core.button(5, down: true); core.button(5, down: false)
    core.button(5, down: true); core.button(5, down: false); timers.fireAll()          // ダブルクリック
    core.button(5, down: true); timers.fireAll(); core.button(5, down: false)          // 長押し
    // 割り当てなし・長押しだけのボタンを短く押す（元のクリックを送り直す動き）
    core.button(3, down: true); core.button(3, down: false)
    core.button(8, down: true); core.button(8, down: false); timers.fireAll()
    // ジェスチャー
    core.button(6, down: true)
    verdicts.append(core.moved(dx: 100, dy: 0, draggingButton: 6))
    core.button(6, down: false)
    // スクロール（反転・拡大・横・トラックパッド）
    verdicts.append(core.scroll(vertical: 3, horizontal: 0, flags: 0, isContinuous: false, now: 1))
    verdicts.append(core.scroll(vertical: 1, horizontal: 0, flags: ModifierSet.command.rawValue, isContinuous: false, now: 2))
    verdicts.append(core.scroll(vertical: 1, horizontal: 0, flags: ModifierSet.shift.rawValue, isContinuous: false, now: 3))
    verdicts.append(core.scroll(vertical: 5, horizontal: 0, flags: 0, isContinuous: true, now: 4))
    // なめらかスクロール
    core.config.scroll.smoothEnabled = true
    verdicts.append(core.scroll(vertical: 2, horizontal: 0, flags: 0, isContinuous: false, now: 5))
    // ふつうのキー（非常停止キー以外）
    verdicts.append(core.keyDown(keyCode: 0, flags: 0))
    timers.fireAll()
    return verdicts
}

// MARK: - 観察モード

@Test func observeModeNeverChangesEventsOrSendsKeys() {
    let out = RecordingOutput()
    let timers = ManualTimers()
    let core = EventCore(config: richConfig(), mayChangeEvents: false, output: out, schedule: timers.scheduler)
    var observations: [String] = []
    core.onObservation = { observations.append($0) }
    var stopped = false
    core.onEmergencyStop = { stopped = true }

    var verdicts = exerciseEverything(core, timers: timers)
    verdicts.append(core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd))

    // イベントは一つも止めない・書き換えない
    #expect(verdicts.allSatisfy { $0 == .pass }, "観察モードの答え: \(verdicts)")
    // キーも、クリックも、拡大も、なめらかスクロールも一切頼まない
    #expect(out.changingCalls.isEmpty, "観察モードで頼まれたこと: \(out.changingCalls)")
    #expect(out.keyEvents.isEmpty)
    #expect(core.heldShortcuts.isEmpty)
    // 本番ならすることは表示する
    #expect(observations.contains { $0.contains("⌃⌥⇧⌘F19 を押し続ける") })
    #expect(observations.contains { $0.contains("⌃⌥⇧⌘F19 を離す") })
    #expect(observations.contains { $0.contains("ダブルクリック → Mission Control") })
    #expect(observations.contains { $0.contains("長押し → ⌘/ を1回押す") })
    #expect(observations.contains { $0.contains("押したまま右へ動かす → 右のデスクトップへ") })
    #expect(observations.contains { $0.contains("中ボタン（ホイール押し込み）を押した → 割り当てなし") })
    #expect(observations.contains { $0.contains("元のクリックをそのまま送る") })
    #expect(observations.contains { $0.contains("拡大") })
    #expect(observations.contains { $0.contains("なめらかスクロール") })
    // 観察モードでも非常停止キーで止まる（キーはほかのアプリにも届く = .pass）
    #expect(stopped)
}

/// 上のテストが「何もしないから通る」だけになっていないことの確認: 同じ操作をお試し（本番と同じ）で行うと、ちゃんと動く。
@Test func sameScenarioInTrialModeDoesChangeEvents() {
    let out = RecordingOutput()
    let timers = ManualTimers()
    let core = EventCore(config: richConfig(), mayChangeEvents: true, output: out, schedule: timers.scheduler)
    let verdicts = exerciseEverything(core, timers: timers)

    #expect(verdicts.contains(.swallow))
    #expect(verdicts.contains(.rewriteScroll))
    #expect(verdicts.contains(.passAsMouseMoved))
    #expect(out.calls.contains(.perform(.back, 5)))
    #expect(out.calls.contains(.perform(.missionControl, 5)))
    #expect(out.calls.contains(.perform(.shortcut, 5)))
    #expect(out.calls.contains(.perform(.spaceRight, 6)))
    #expect(out.calls.contains(.click(8)))
    #expect(out.calls.contains(.zoom(1)))
    #expect(out.calls.contains(.smooth(-2, 0)))
    #expect(!out.keyEvents.isEmpty)
    // 押し続けは押して離したので、最後には何も押されていない
    #expect(pressedKeys(after: out.keyEvents).isEmpty)
    // 割り当てなしの中ボタンは通常イベントでも止めない
    #expect(core.buttonEventVerdict(3) == .pass)
}

// MARK: - お試しモードの 3 つの止め方

/// ボタン4（⌃⌥⇧⌘F19）とボタン7（⌘/）を押し続けている状態を作る。
private func holdingCore() -> (EventCore, RecordingOutput) {
    let out = RecordingOutput()
    let timers = ManualTimers()
    let core = EventCore(config: richConfig(), mayChangeEvents: true, output: out, schedule: timers.scheduler)
    core.button(4, down: true)
    core.button(7, down: true)
    let pressed = pressedKeys(after: out.keyEvents)
    // F19・/ と、⌃(59) ⌥(58) ⇧(56) ⌘(55) が押されている
    #expect(Set(pressed.keys) == [80, 44, 59, 58, 56, 55])
    return (core, out)
}

private func expectAllReleased(_ out: RecordingOutput, _ label: String) {
    let pressed = pressedKeys(after: out.keyEvents)
    #expect(pressed.isEmpty, "\(label): まだ押されているキー \(pressed)")
    // 最後に送ったイベントには、修飾キーの印が残っていない
    #expect((out.keyEvents.last?.flags ?? 1) & ModifierSet.all.rawValue == 0, "\(label): 修飾キーの印が残っている")
}

@Test func trialStopsByTimeUpAndReleasesAllKeys() {
    let (core, out) = holdingCore()
    let session = TrialSession(start: 100, duration: RunMode.trialDuration) { _ in core.releaseEverything() }
    session.tick(now: 100 + 599)
    #expect(!session.isStopped)
    #expect(!pressedKeys(after: out.keyEvents).isEmpty)
    session.tick(now: 100 + 600)
    #expect(session.stopReason == .timeUp)
    expectAllReleased(out, "時間切れ")
}

@Test func trialStopsByEmergencyKeyAndReleasesAllKeys() {
    let (core, out) = holdingCore()
    let session = TrialSession(start: 0) { _ in core.releaseEverything() }
    core.onEmergencyStop = { session.stop(.emergencyKey) }
    // ⌃⌥⌘ が足りない S では止まらない
    #expect(core.keyDown(keyCode: EmergencyStop.keyCode, flags: ModifierSet.command.rawValue) == .pass)
    #expect(!session.isStopped)
    // ⌃⌥⌘S で止まり、そのキーはほかのアプリに届けない
    #expect(core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd) == .swallow)
    #expect(session.stopReason == .emergencyKey)
    expectAllReleased(out, "⌃⌥⌘S")
}

@Test func trialStopsByMenuAndReleasesAllKeys() {
    let (core, out) = holdingCore()
    let session = TrialSession(start: 0) { _ in core.releaseEverything() }
    session.stop(.menu)
    #expect(session.stopReason == .menu)
    expectAllReleased(out, "今すぐ止める")
}

@Test func trialStopRunsOnlyOnce() {
    let (core, out) = holdingCore()
    var stopCount = 0
    let session = TrialSession(start: 0, duration: 10) { _ in
        stopCount += 1
        core.releaseEverything()
    }
    session.stop(.emergencyKey)
    let afterFirst = out.keyEvents.count
    session.stop(.menu)                 // ホットキーとイベントタップの両方から来ても
    session.tick(now: 1000)             // 時間切れが重なっても
    #expect(stopCount == 1)
    #expect(session.stopReason == .emergencyKey)
    #expect(out.keyEvents.count == afterFirst)   // 二重に離さない
    expectAllReleased(out, "二重の止め")
}

@Test func keySequencePressAndReleaseIsBalanced() {
    let down = KeySequence.press(f19AllMods, down: true)
    let up = KeySequence.press(f19AllMods, down: false)
    #expect(down.map(\.keyCode) == [59, 58, 56, 55, 80])   // ⌃⌥⇧⌘ の順に押してから F19
    #expect(up.map(\.keyCode) == [80, 55, 56, 58, 59])     // F19 を離してから逆順
    #expect(pressedKeys(after: down + up).isEmpty)
    #expect(up.last!.flags == 0)
}

// MARK: - 許可の案内の文

@Test func permissionGuideMatchesMode() {
    let trial = PermissionGuide.forMode(.trial)
    let trialText = ([trial.title, trial.intro, trial.relaunchNote] + trial.steps).joined(separator: "\n")
    #expect(trial.needsAccessibility)
    #expect(trialText.contains("build/MouseMateTrial.app"))
    #expect(trialText.contains("MouseMate（お試し）"))
    #expect(!trialText.contains("/Applications/MouseMate.app"))
    #expect(trial.relaunchNote.contains("10 分に戻って最初から"))

    let observe = PermissionGuide.forMode(.observe)
    let observeSteps = observe.steps.joined(separator: "\n")
    #expect(!observe.needsAccessibility)
    #expect(observeSteps.contains("build/MouseMateTrial.app"))
    #expect(!observeSteps.contains("アクセシビリティ"))
    #expect(observe.intro.contains("「アクセシビリティ」は求めません"))

    let normal = PermissionGuide.forMode(.normal)
    #expect(normal.steps.joined().contains("/Applications/MouseMate.app"))
    #expect(!normal.steps.joined().contains("MouseMateTrial"))
    #expect(trial.numberedSteps.hasPrefix("① 「システム設定を開く」を押す"))
}
