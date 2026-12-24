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
    var delays: [TimeInterval] { pending.map { $0.delay } }

    func fireWheelTimers() {
        let due = pending.filter { $0.delay == PressInterval.grace }
        pending.removeAll { $0.delay == PressInterval.grace }
        due.forEach { $0.fire() }
    }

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

@Test func compoundRoundTripAndUniqueConditions() throws {
    var b = ButtonConfig(buttonNumber: 5, actions: [.click: .init(kind: .back), .doubleClick: .init(kind: .forward)])
    let collision = b.move(.click, to: .doubleClick)
    #expect(!collision)
    #expect(b.action(for: .click)?.kind == .back)
    let moved = b.move(.doubleClick, to: .tripleHold)
    #expect(moved)
    #expect(b.action(for: .doubleClick) == nil)
    for wheel in WheelAction.allCases {
        for drag in DragAction.allCases {
            b.wheel = wheel
            b.dragMode = drag
            #expect(!b.canHold)
            #expect(!b.canAdd(.dragRight))
            var c = AppConfig()
            c.buttons = [b]
            let restored = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(c))
            #expect(restored == c)
        }
    }
}

@Test func compoundCancelsClicksAndTimers() {
    for live in [false, true] {
        for drag in DragAction.allCases {
            for wheel in WheelAction.allCases {
                var c = AppConfig()
                var b = ButtonConfig(buttonNumber: 5)
                b.wheel = wheel
                b.dragMode = drag
                for t in [Trigger.click, .doubleClick, .tripleClick, .longPress, .doubleHold, .tripleHold] {
                    b.actions[t] = .init(kind: .shortcut, shortcut: cmdSlashKey)
                }
                c.buttons = [b]
                let timers = ManualTimers()
                let out = RecordingOutput()
                let core = EventCore(config: c, mayChangeEvents: live, output: out, schedule: timers.scheduler)
                for level in 1...3 {
                    for usingWheel in [false, true] {
                        out.calls.removeAll()
                        for _ in 1..<level {
                            core.button(5, down: true)
                            core.button(5, down: false)
                        }
                        core.button(5, down: true)
                        for tick in 0..<2 {
                            let verdict = usingWheel
                                ? core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                              now: 1 + Double(tick) * 0.1)
                                : core.moved(dx: 60, dy: 0, draggingButton: 5)
                            #expect(verdict == (live ? .swallow : .pass))
                        }
                        timers.fireAll()
                        core.button(5, down: false)
                        timers.fireAll()
                        let once = usingWheel ? (wheel == .spaces || wheel == .desktop) : drag == .spaces
                        #expect(out.changingCalls.count == (live ? (once ? 1 : 2) : 0))
                        #expect(!out.calls.contains(.perform(.shortcut, 5)))
                        #expect(out.keyEvents.isEmpty && core.heldShortcuts.isEmpty && timers.count == 0)
                    }
                }
            }
        }
    }
}

@Test func clickLevelsAndConflict() {
    var b = ButtonConfig(buttonNumber: 4)
    for t in [Trigger.click, .doubleClick, .tripleClick, .longPress, .doubleHold, .tripleHold] {
        b.actions[t] = .init(kind: .back)
    }
    for level in 1...3 {
        for hold in [true, false] {
            let m = ButtonStateMachine(config: b)
            var results: [ButtonEffect] = []
            for i in 1...level {
                results += m.down()
                if i == level && hold { results += m.timerFired() }
                results += m.up()
            }
            results += m.timerFired()
            let expected: [Trigger] = hold ? [.longPress, .doubleHold, .tripleHold] : [.click, .doubleClick, .tripleClick]
            #expect(results.compactMap { if case .perform(let t) = $0 { return t }; return nil } == [expected[level - 1]])
        }
    }
    b.actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey, holdWhilePressed: true)
    b.wheel = .fast
    let m = ButtonStateMachine(config: b)
    #expect(m.down().isEmpty && m.up().isEmpty)
}

@Test func compoundTimeoutEmergencyAndSimultaneousButtons() {
    var c = AppConfig()
    for index in [1, 2] {
        c.buttons[index].actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey)
        c.buttons[index].dragMode = .scroll
        c.buttons[index].wheel = .zoom
    }
    let out = RecordingOutput()
    let timers = ManualTimers()
    let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
    core.onEmergencyStop = {}
    core.button(4, down: true)
    core.button(5, down: true)
    _ = core.moved(dx: 55, dy: 0)
    core.button(4, down: false)
    core.button(5, down: false)
    #expect(out.changingCalls.isEmpty)
    for emergency in [false, true] {
        core.button(5, down: true)
        #expect(core.moved(dx: 60, dy: 0) == .swallow)
        if emergency {
            _ = core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
        } else {
            timers.fireAll()
        }
        #expect(core.moved(dx: 1, dy: 0) == .pass)
        core.button(5, down: false)
        #expect(timers.count == 0 && core.heldShortcuts.isEmpty)
        #expect(!out.calls.contains(.perform(.shortcut, 5)))
    }
}

@Test func legacyButtonAndShortcutCancellation() throws {
    let data = Data(#"{"buttons":[{"buttonNumber":5,"actions":{"click":{"kind":"shortcut","shortcut":{"keyCode":44,"modifiers":1048576,"keyLabel":"/"},"holdWhilePressed":false}}}]}"#.utf8)
    let c = try JSONDecoder().decode(AppConfig.self, from: data)
    #expect(c.button(5)?.wheel == nil && c.button(5)?.dragMode == nil)
    let out = RecordingOutput()
    let timers = ManualTimers()
    let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
    core.button(5, down: true)
    _ = core.moved(dx: 50, dy: 0)
    core.button(5, down: false)
    core.button(5, down: true)
    #expect(core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: 0) == .pass)
    core.button(5, down: false)
    #expect(out.changingCalls.isEmpty)
    core.button(5, down: true)
    #expect(core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: true, now: 1) == .pass)
    core.button(5, down: false)
    #expect(out.changingCalls == [.perform(.shortcut, 5)])
}

@Test func wheelReorderingRegression() {
    for early in [true, false] {
        var c = AppConfig()
        c.buttons[2].actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey)
        c.buttons[2].wheel = .zoom
        let out = RecordingOutput(), timers = ManualTimers()
        let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
        func wheel() {
            _ = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: 1)
        }
        if early { wheel() }
        core.button(5, down: true)
        core.button(5, down: false)
        if !early { wheel() }
        timers.fireAll()
        #expect(out.changingCalls.isEmpty)
    }
}

@Test func wheelEvidenceAndGraceBoundaries() {
    for early in [false, true] {
        for gap in [0.019, 0.020, 0.021] {
            for scenario in ["arrival", "separate", "reordered", "otherDevice", "continuous"] {
                var c = AppConfig()
                c.buttons[2].wheel = .zoom
                c.buttons[2].actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey)
                let out = RecordingOutput(), timers = ManualTimers()
                let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
                let known = scenario != "arrival"
                let t = scenario == "separate" ? (early ? 0.999 : 1.101) : 1.05
                func wheel() {
                    let s = InputStamp(event: known ? t : nil, device: scenario == "otherDevice" ? 8 : 7,
                                       received: early ? 2 - gap : 2.1 + gap)
                    _ = core.scroll(vertical: 1, horizontal: 0, flags: 0,
                                    isContinuous: scenario == "continuous", now: 2, stamp: s)
                }
                if early { wheel() }
                core.button(5, down: true, stamp: InputStamp(event: known ? 1 : nil, device: 7, received: 2))
                core.button(5, down: false, stamp: InputStamp(event: known ? 1.1 : nil, device: 7, received: 2.1))
                if !early {
                    if gap > 0.020 { timers.fireAll() }
                    wheel()
                }
                timers.fireAll()
                let cancel = gap <= 0.020 && (scenario == "arrival" || scenario == "reordered")
                #expect(out.changingCalls == (cancel ? [] : [.perform(.shortcut, 5)]))
                #expect(timers.count == 0)
            }
        }
    }
}

@Test func pendingWheelClickStopsSafely() {
    for observe in [false, true] {
        for disable in [false, true] {
            var c = AppConfig()
            c.buttons[2].actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey)
            c.buttons[2].wheel = .zoom
            let out = RecordingOutput(), timers = ManualTimers()
            let core = EventCore(config: c, mayChangeEvents: !observe, output: out, schedule: timers.scheduler)
            core.onEmergencyStop = {}
            core.button(5, down: true, stamp: InputStamp(device: 7))
            let verdict = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                      now: 1, stamp: InputStamp(device: 8))
            #expect(verdict == .pass)
            core.button(5, down: false, stamp: InputStamp(device: 7))
            #expect(timers.count == 1)
            if disable {
                core.config.enabled = false
            } else {
                _ = core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
            }
            #expect(timers.count == 0)
            timers.fireAll()
            #expect(out.changingCalls.isEmpty && core.heldShortcuts.isEmpty)
            if observe && disable { #expect(out.calls == [.stopSmooth]) }
        }
    }
}

@Test func legacyStoreSurvivesRollbackAndReupgrade() throws {
    var legacy = AppConfig()
    legacy.buttons[1].actions[.click] = .init(kind: .back)
    let bytes = try JSONEncoder().encode(legacy)
    var store = ["config.v1": bytes]
    var current = try #require(ConfigStore.read { store[$0] })
    #expect(current == legacy)
    current.buttons[2].actions[.tripleClick] = .init(kind: .rightClick)
    current.buttons[2].wheel = .precise
    try ConfigStore.save(current) { store[$1] = $0 }
    #expect(store["config.v1"] == bytes)
    #expect(ConfigStore.read { store[$0] } == current)
    legacy.enabled = false
    let olderEdit = try JSONEncoder().encode(legacy)
    store["config.v1"] = olderEdit
    #expect(ConfigStore.read { store[$0] } == current)
    current.buttons[2].wheel = nil
    try ConfigStore.save(current) { store[$1] = $0 }
    #expect(store["config.v1"] == olderEdit)
    #expect(ConfigStore.read { store[$0] } == current)
    store["config.v2"] = Data()
    #expect(ConfigStore.read { store[$0] } == legacy)
}

@Test func lateWheelDoesNotCancelNextIndependentClick() {
    var c = AppConfig()
    c.buttons[2].actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey)
    c.buttons[2].wheel = .zoom
    let out = RecordingOutput(), timers = ManualTimers()
    let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
    for t in [1.0, 1.01] {
        core.button(5, down: true, stamp: InputStamp(event: t))
        core.button(5, down: false, stamp: InputStamp(event: t + 0.005))
    }
    #expect(out.changingCalls.isEmpty)
    _ = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                    now: 1.016, stamp: InputStamp(event: 1.002))
    timers.fireAll()
    #expect(out.changingCalls == [.perform(.shortcut, 5)])
}

private final class OrderProbe {
    let out = RecordingOutput()
    let timers = ManualTimers()
    let core: EventCore
    init(_ count: Int = 1, withWheel: Bool = true) {
        var c = AppConfig()
        var b = ButtonConfig(buttonNumber: 5)
        let trigger: Trigger = [.click, .doubleClick, .tripleClick][count - 1]
        b.actions[trigger] = .init(kind: .shortcut, shortcut: f19AllMods)
        b.wheel = withWheel ? .zoom : nil
        b.dragMode = .spaces
        c.buttons = [b]
        core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
        core.onEmergencyStop = {}
    }
    func button(_ down: Bool, _ i: Int) {
        let t = 1 + Double(i) * 0.008 + (down ? 0 : 0.005)
        core.button(5, down: down, stamp: .init(event: t, device: 7, received: t + 1))
    }
    func click(_ i: Int) { button(true, i); button(false, i) }
    @discardableResult func wheel(_ time: Double?, _ arrival: Double, device: UInt? = 7) -> TapVerdict {
        core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: arrival,
                    stamp: .init(event: time, device: device, received: arrival))
    }
    func finish() -> [RecordingOutput.Call] {
        timers.fireAll()
        timers.fireAll()
        #expect(timers.count == 0 && core.heldShortcuts.isEmpty)
        return out.changingCalls
    }
}

@Test func lateWheelInEarlierPress() {
    for count in [2, 3] {
        for i in 0..<(count - 1) {
            let p = OrderProbe(count)
            for j in 0..<count { p.click(j) }
            p.wheel(1.003 + Double(i) * 0.008, count == 2 ? 2.014 : 2.022)
            #expect(p.finish().isEmpty)
        }
    }
}

@Test func earlyWheelOutsidePress() {
    let p = OrderProbe()
    p.wheel(1.006, 1.99)
    p.click(0)
    #expect(p.finish() == [.perform(.shortcut, 5)])
}

@Test func otherDeviceDuringDrag() {
    for enabled in [false, true] {
        let p = OrderProbe(withWheel: enabled)
        p.button(true, 0)
        _ = p.core.moved(dx: 100, dy: 0)
        #expect(p.wheel(1.002, 2.002, device: 8) == .pass)
        #expect(p.wheel(1.003, 2.003, device: nil) == .swallow)
        p.button(false, 0)
        #expect(p.finish() == [.perform(.spaceRight, 5)])
    }
}

@Test func wheelSourceInclusiveBoundary() {
    for sign in [-1.0, 1.0] {
        for gap in [0.001999, 0.002, 0.002001] {
            let t = 1 + sign * gap
            #expect(WheelSource.device(at: 1, samples: [(t, 7)]) == (gap <= 0.002 ? 7 : nil))
        }
    }
    #expect(WheelSource.device(at: 1, samples: [(1, 7), (1, 8)]) == nil)
}

@Test func separateWheelBetweenPresses() {
    for count in [2, 3] {
        for beforeNext in [false, true] {
            let p = OrderProbe(count)
            p.click(0)
            if beforeNext { p.wheel(1.006, 2.006) }
            for j in 1..<count { p.click(j) }
            if !beforeNext { p.wheel(1.006, 2.022) }
            #expect(p.finish() == [.perform(.shortcut, 5)])
        }
    }
}

@Test func lateDuringNextPressAndUnknownWheel() {
    for arrival in ["down", "waiting", "unknown", "unknownDevice"] {
        let p = OrderProbe(3)
        p.click(0)
        p.button(true, 1)
        if arrival == "down" { p.wheel(1.003, 2.009) }
        p.button(false, 1)
        if arrival == "waiting" { p.wheel(1.003, 2.014) }
        if arrival == "unknown" { p.wheel(nil, 2.014, device: nil) }
        p.click(2)
        if arrival == "unknownDevice" { p.wheel(1.011, 2.022, device: nil) }
        #expect(p.finish().isEmpty)
    }
}

@Test func exactTimerTieAndStopAfterTriple() {
    for order in ["wheelFirst", "timerFirst", "stop", "disable", "disconnect"] {
        let p = OrderProbe(3)
        for i in 0..<3 { p.click(i) }
        switch order {
        case "timerFirst": p.timers.fireAll()
        case "stop": _ = p.core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
        case "disable": p.core.config.enabled = false
        case "disconnect": p.core.releaseEverything()
        default: break
        }
        if order.hasSuffix("First") { p.wheel(1.003, 2.041) }
        #expect(p.finish() == (order == "timerFirst" ? [.perform(.shortcut, 5)] : []))
    }
}

@Test func cancellationDoesNotRenumberOrLeakToNextSequence() {
    for unknown in [true, false] {
        let p = OrderProbe(3)
        for t in [Trigger.click, .doubleClick, .tripleHold] {
            p.core.config.buttons[0].actions[t] = .init(kind: .shortcut, shortcut: f19AllMods)
        }
        p.click(0)
        p.wheel(unknown ? nil : 1.003, 2.006, device: nil)
        p.click(1)
        p.click(2)
        #expect(p.finish().isEmpty)
        p.click(10)
        #expect(p.finish() == [.perform(.shortcut, 5)])
    }
}

@Test func earlyWheelRecheckedAgainstAllReleaseTimes() {
    for event in [1.003, 1.006, 1.011, 1.014, 1.019, 1.022] {
        let p = OrderProbe(3)
        p.wheel(event, 1.999)
        for i in 0..<3 { p.click(i) }
        let inside = [1.003, 1.011, 1.019].contains(event)
        #expect(p.finish() == (inside ? [] : [.perform(.shortcut, 5)]))
    }
}

@Test func delayedReleaseWheel() {
    for t in [1.003, 1.006] {
        let p = OrderProbe()
        p.button(true, 0)
        let verdict = p.wheel(t, 2.004)
        #expect(p.out.changingCalls.isEmpty)
        p.button(false, 0)
        let calls = p.finish()
        #expect(calls == (t == 1.003 ? [.zoom(1)] : [.perform(.shortcut, 5)]))
        #expect(verdict == .swallow)
    }
}

@Test func missingTimeDoesNotRestartAsSingle() {
    let p = OrderProbe(3)
    p.core.config.buttons[0].actions[.click] = .init(kind: .shortcut, shortcut: f19AllMods)
    p.click(0)
    p.button(true, 1)
    p.wheel(nil, 2.009)
    p.button(false, 1)
    p.click(2)
    #expect(p.finish() == [.zoom(1)])
}

@Test func physicalTimeVersusDeliveryOrder() {
    for physical in [0.999, 1.000, 1.003, 1.005, 1.006] {
        for order in 0...2 {
            let p = OrderProbe()
            var ordinary = 0
            let inside = (1.0...1.005).contains(physical)
            func sendWheel() {
                let arrival = [1.99, 2.004, 2.010][order]
                let verdict = p.core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                            now: arrival, stamp: .init(event: physical, device: 7, received: arrival)) {
                    { result in
                        #expect(result == .pass)
                        ordinary += 1
                    }
                }
                if verdict == .pass { ordinary += 1 }
            }
            if order == 0 { sendWheel() }
            p.button(true, 0)
            if order == 1 { sendWheel() }
            p.button(false, 0)
            if order == 2 { sendWheel() }
            let calls = p.finish()
            // 押下通知前・解除通知後に通過済みのイベントを二重送出しない。
            let zoom = inside && order == 1
            #expect(ordinary == (zoom ? 0 : 1))
            #expect(calls == (zoom ? [.zoom(1)] : inside ? [] : [.perform(.shortcut, 5)]))
        }
    }
}

@Test func deferredWheelCancellationAndDeadline() {
    for mode in ["emergency", "disable", "release", "timer", "observe", "rewrite", "smooth", "copyFailed"] {
        let p = OrderProbe()
        var replays: [TapVerdict] = []
        if mode == "rewrite" { p.core.config.scroll.reverseVertical = true }
        if mode == "smooth" { p.core.config.scroll.smoothEnabled = true }
        let core = mode == "observe"
            ? EventCore(config: p.core.config, mayChangeEvents: false, output: p.out, schedule: p.timers.scheduler)
            : p.core
        core.button(5, down: true, stamp: .init(event: 1, device: 7, received: 2))
        let verdict = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: 2.004,
                                  stamp: .init(event: 1.006, device: 7, received: 2.004)) {
            #expect(mode != "observe")
            if mode == "copyFailed" { return nil }
            return { replays.append($0) }
        }
        #expect(verdict == (["observe", "copyFailed"].contains(mode) ? .pass : .swallow))
        #expect(p.out.changingCalls.isEmpty && replays.isEmpty)
        switch mode {
        case "emergency": _ = core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
        case "disable": core.config.enabled = false
        case "release": core.releaseEverything()
        case "timer": p.timers.fireAll()
        default: break
        }
        core.button(5, down: false, stamp: .init(event: 1.005, device: 7, received: 2.005))
        let calls = p.finish()
        #expect(replays == (mode == "rewrite" ? [.rewriteScroll] : []))
        switch mode {
        case "timer": #expect(calls == [.zoom(1)])
        case "rewrite": #expect(calls == [.perform(.shortcut, 5)])
        case "smooth": #expect(calls == [.smooth(1, 0), .perform(.shortcut, 5)])
        default: #expect(calls.isEmpty)
        }
    }
}

@Test func wheelBatchHasSingleOwner() {
    let p = OrderProbe()
    var ordinary = 0
    p.button(true, 0)
    for time in [1.003, 1.006, 1.004] {
        _ = p.core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: 2.004,
                          stamp: .init(event: time, device: 7, received: 2.004)) {
            { _ in ordinary += 1 }
        }
    }
    p.button(false, 0)
    // 1ms間隔の2件は1回に間引く。解除後の独立した1件だけを再送する。
    #expect(p.finish() == [.zoom(1)])
    #expect(ordinary == 1)
}

@Test func wheelBeforeLongPressDeadline() {
    let p = OrderProbe()
    p.core.config.buttons[0].actions[.longPress] = .init(kind: .shortcut, shortcut: f19AllMods)
    p.button(true, 0)
    p.timers.fireAll()
    p.wheel(1.441, 2.451)
    p.core.button(5, down: false, stamp: .init(event: 1.460, device: 7, received: 2.460))
    #expect(p.finish() == [.zoom(1)])
}

@Test func motionBeforeReleaseReportedLate() {
    let p = OrderProbe()
    p.click(0)
    _ = p.core.moved(dx: 100, dy: 0, stamp: .init(event: 1.003, device: 7, received: 2.008))
    #expect(p.finish().isEmpty)
}

@Test func wheelTiePreservesArrivalOrder() {
    for _ in 0..<10 {
        let p = OrderProbe()
        var ids: [Int] = []
        p.button(true, 0)
        for i in 0..<4 {
            let r = 2.001 + Double(i) * 0.001
            _ = p.core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: r,
                              stamp: .init(event: 1.006, device: 7, received: r)) {
                { _ in ids.append(i) }
            }
        }
        p.button(false, 0)
        #expect(ids == [0, 1, 2, 3])
        #expect(p.finish() == [.perform(.shortcut, 5)])
    }
}

@Test func physicalHoldBoundaryAndIndependentWheel() {
    for time in [1.449999, 1.450, 1.450001] {
        for device in [UInt(7), 8] {
            let p = OrderProbe()
            p.core.config.buttons[0].actions[.longPress] = .init(kind: .back)
            p.button(true, 0)
            p.timers.fireAll()
            #expect(p.out.changingCalls.isEmpty)
            let verdict = p.wheel(time, 2.451, device: device)
            p.core.button(5, down: false, stamp: .init(event: 1.46, device: 7, received: 2.46))
            let inside = device == 7 && time <= 1.45
            #expect(verdict == (inside ? .swallow : .pass))
            #expect(p.finish() == (inside ? [.zoom(1)] : [.perform(.back, 5)]))
        }
    }
    let p = OrderProbe()
    p.core.config.buttons[0].actions[.longPress] = .init(kind: .back)
    p.button(true, 0)
    p.timers.fireAll()
    p.timers.fireAll()
    #expect(p.wheel(1.441, 2.471) == .pass)
    p.core.button(5, down: false, stamp: .init(event: 1.5, device: 7, received: 2.5))
    #expect(p.finish() == [.perform(.back, 5)])
}

@Test func motionIntervalsAndDevices() {
    for count in 1...3 {
        for wheel in [true, false] {
            for (time, device, cancel) in [(1.005, UInt(7), true), (1.006, 7, false), (1.004, 8, false)] {
                let p = OrderProbe(count, withWheel: wheel)
                p.button(true, 0)
                _ = p.core.moved(dx: 21, dy: 0, stamp: .init(event: 1.001, device: 7, received: 2.001))
                p.button(false, 0)
                for i in 1..<count { p.click(i) }
                _ = p.core.moved(dx: 19, dy: 0, stamp: .init(event: time, device: device, received: 2.022))
                #expect(p.finish() == (cancel ? [] : [.perform(.shortcut, 5)]))
            }
        }
    }
}

@Test func stoppedTimersCannotEmit() {
    for mode in ["emergency", "disable", "disconnect", "observe"] {
        for pending in ["hold", "wheel", "click"] {
            let p = OrderProbe()
            var c = p.core.config
            c.buttons[0].actions[.longPress] = .init(kind: .back)
            let core = EventCore(config: c, mayChangeEvents: mode != "observe", output: p.out, schedule: p.timers.scheduler)
            core.onEmergencyStop = {}
            core.button(5, down: true, stamp: .init(event: 1, device: 7, received: 2))
            p.timers.fireAll()
            var replayed = false
            if pending == "wheel" {
                _ = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: 2.451,
                                stamp: .init(event: 1.441, device: 7, received: 2.451)) {
                    { _ in replayed = true }
                }
            }
            if pending == "click" {
                core.button(5, down: false, stamp: .init(event: 1.449, device: 7, received: 2.451))
            }
            #expect(p.timers.count > 0)
            switch mode {
            case "emergency": _ = core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
            case "disable": core.config.enabled = false
            case "disconnect": core.releaseEverything()
            default: break
            }
            if mode != "observe" {
                #expect(p.timers.count == 0)
                #expect(!core.hasPendingInput)
            }
            core.button(5, down: false, stamp: .init(event: 1.46, device: 7, received: 2.46))
            #expect(p.finish().isEmpty)
            #expect(!replayed)
        }
    }
}

@Test func lateMotionCancelsOnlyBeforeHoldDeadline() {
    for level in 1...3 {
        for offset in [0.449, 0.451] {
            let p = OrderProbe(level)
            let trigger: Trigger = [.longPress, .doubleHold, .tripleHold][level - 1]
            p.core.config.buttons[0].actions[trigger] = .init(kind: .back)
            for i in 0..<(level - 1) { p.click(i) }
            let start = 1 + Double(level - 1) * 0.008
            p.button(true, level - 1)
            p.timers.fireAll()
            p.core.button(5, down: false, stamp: .init(event: start + 0.46, device: 7, received: start + 1.46))
            _ = p.core.moved(dx: 40, dy: 0, stamp: .init(event: start + offset, device: 7, received: start + 1.463))
            #expect(p.finish() == (offset < 0.45 ? [] : [.perform(.back, 5)]))
        }
    }
}

@Test func holdNanosecondBoundary() {
    for startMS in [1000, 1001, 1002, 1003, 86_400_003, 1_234_567_891] {
        let s = Double(startMS) / 1000
        for offset in [-1, 0, 1] {
            let t = Double((startMS + 450) * 1_000_000 + offset) / 1e9
            for wheel in [true, false] {
                let p = OrderProbe()
                p.core.config.buttons[0].actions[.longPress] = .init(kind: .back)
                p.core.button(5, down: true, stamp: .init(event: s, device: 7, received: s + 1))
                p.timers.fireAll()
                if wheel {
                    p.wheel(t, s + 1.451)
                } else {
                    _ = p.core.moved(dx: 100, dy: 0, stamp: .init(event: t, device: 7, received: s + 1.451))
                }
                p.core.button(5, down: false, stamp: .init(event: s + 0.46, device: 7, received: s + 1.46))
                let expected: RecordingOutput.Call = offset > 0 ? .perform(.back, 5)
                    : wheel ? .zoom(1) : .perform(.spaceRight, 5)
                #expect(p.finish() == [expected], "start=\(startMS), ns=\(offset), wheel=\(wheel)")
            }
        }
    }
}

@Test func unassignedWheelChecksRelease() {
    for t in [1.003, 1.005, 1.006] {
        let p = OrderProbe(withWheel: false)
        p.button(true, 0)
        #expect(p.wheel(t, 2.004) == .pass)
        p.button(false, 0)
        #expect(p.finish() == (t > 1.005 ? [.perform(.shortcut, 5)] : []))
    }
}

@Test func wheelOrderAcrossClickLevels() {
    for assigned in [false, true] {
        for level in 1...3 {
            for order in 0...2 {
                for physical in [1.003, 1.006] {
                    let p = OrderProbe(level, withWheel: assigned)
                    var ordinary = 0
                    func wheel() {
                        let arrival = [1.999, 2.004, 2.007][order]
                        let result = p.core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                                   now: arrival, stamp: .init(event: physical, device: 7, received: arrival)) {
                            #expect(assigned)
                            return { _ in ordinary += 1 }
                        }
                        if result == .pass { ordinary += 1 }
                    }
                    for i in 0..<(level - 1) { p.click(i - level + 1) }
                    if order == 0 { wheel() }
                    p.button(true, 0)
                    if order == 1 { wheel() }
                    p.button(false, 0)
                    if order == 2 { wheel() }
                    let zoom = assigned && order == 1 && physical == 1.003
                    let expected: [RecordingOutput.Call] = zoom ? [.zoom(1)] :
                        physical == 1.006 ? [.perform(.shortcut, 5)] : []
                    #expect(p.finish() == expected)
                    #expect(ordinary == (zoom ? 0 : 1))
                }
            }
        }
    }
}

@Test func partialTimestampsDoNotLeavePressActive() {
    for mask in 0..<8 {
        for assigned in [false, true] {
            let p = OrderProbe(withWheel: assigned)
            p.core.button(5, down: true, stamp: .init(event: mask & 1 == 0 ? 1 : nil, device: 7, received: 2))
            let verdict = p.wheel(mask & 2 == 0 ? 1.003 : nil, 2.004)
            p.core.button(5, down: false, stamp: .init(event: mask & 4 == 0 ? 1.005 : nil, device: 7, received: 2.005))
            #expect(verdict == (assigned ? .swallow : .pass))
            #expect(p.finish() == (assigned ? [.zoom(1)] : []))
            #expect(!p.core.hasPendingInput)
            p.click(10)
            #expect(p.finish().last == .perform(.shortcut, 5))
        }
    }
}

@Test func unassignedWheelObservationAndStop() {
    for mode in ["observe", "stop", "disable", "disconnect"] {
        for t in [1.003, 1.006, nil] {
            let p = OrderProbe(withWheel: false)
            let core = EventCore(config: p.core.config, mayChangeEvents: mode != "observe",
                                 output: p.out, schedule: p.timers.scheduler)
            core.onEmergencyStop = {}
            core.button(5, down: true, stamp: .init(event: 1, device: 7, received: 2))
            let verdict = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                      now: 2.004, stamp: .init(event: t, device: 7, received: 2.004)) {
                Issue.record("未割当ホイールのコピーは不要")
                return nil
            }
            #expect(verdict == .pass)
            switch mode {
            case "stop": _ = core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
            case "disable": core.config.enabled = false
            case "disconnect": core.releaseEverything()
            default: break
            }
            core.button(5, down: false, stamp: .init(event: 1.005, device: 7, received: 2.005))
            #expect(p.finish().isEmpty)
            #expect(!core.hasPendingInput)
        }
    }
}

@Test func wheelWinsForEntirePress() {
    for mode in [WheelAction.zoom, .horizontal, .spaces] {
        for second in [false, true] {
            for flush in [false, true] {
                let p = OrderProbe()
                var b = ButtonConfig(buttonNumber: 4)
                b.actions[second ? .doubleHold : .longPress] = .init(kind: .back)
                b.wheel = mode
                p.core.config.buttons = [b]
                func button(_ down: Bool, _ t: Double) {
                    p.core.button(4, down: down, stamp: .init(event: t, device: 7, received: t + 1))
                }
                if second { button(true, 0.9); button(false, 0.93) }
                button(true, 1)
                var replayed = false
                for i in 1...9 {
                    let t = 1 + Double(i) / 10
                    let v = p.core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                          now: t + 1, stamp: .init(event: t, device: 7, received: t + 1)) {
                        { _ in replayed = true }
                    }
                    #expect(v == .swallow)
                    if flush { p.timers.fireWheelTimers() }
                }
                button(false, 1.95)
                let effect: RecordingOutput.Call = mode == .zoom ? .zoom(1) :
                    mode == .horizontal ? .smooth(0, 1) : .perform(.spaceLeft, 4)
                #expect(p.finish() == Array(repeating: effect, count: mode == .spaces ? 1 : 9))
                #expect(!replayed)
            }
        }
    }
}

@Test func independentClickAfterCommittedWheel() {
    let p = OrderProbe(2)
    p.core.config.buttons[0].actions[.click] = .init(kind: .back)
    p.button(true, 0)
    p.wheel(1.1, 2.1)
    p.timers.fireWheelTimers()
    p.core.button(5, down: false, stamp: .init(event: 1.2, device: 7, received: 2.2))
    p.core.button(5, down: true, stamp: .init(event: 1.35, device: 7, received: 2.35))
    p.core.button(5, down: false, stamp: .init(event: 1.36, device: 7, received: 2.36))
    #expect(p.finish() == [.zoom(1), .perform(.back, 5)])
}

@Test func zoomBurstNeverLeaksWheel() {
    let p = OrderProbe()
    p.button(true, 0)
    for ms in 1...121 {
        let t = 1 + Double(ms) / 1000
        #expect(p.wheel(t, t + 1) == .swallow)
    }
    p.core.button(5, down: false, stamp: .init(event: 1.15, device: 7, received: 2.15))
    #expect(p.finish() == Array(repeating: .zoom(1), count: 3))
}

@Test func legacyHoldSurvivesShortcutRecording() throws {
    let hidden = ActionConfig(kind: .back)
    var b = ButtonConfig(buttonNumber: 4, actions: [
        .click: .init(kind: .shortcut, shortcut: cmdSlashKey, holdWhilePressed: true),
        .doubleClick: hidden, .dragRight: hidden
    ])
    var replacement = try #require(b.holdAction)
    replacement.shortcut = f19AllMods
    b.updateAction(replacement, for: .click)
    let restored = try JSONDecoder().decode(ButtonConfig.self, from: JSONEncoder().encode(b))
    #expect(restored.holdAction?.shortcut == f19AllMods)
    #expect(restored.actions[.doubleClick] == hidden && restored.actions[.dragRight] == hidden)
    let m = ButtonStateMachine(config: restored)
    #expect(m.down().contains(.holdBegin))
    #expect(m.drag(dx: 100, dy: 0).isEmpty)
    #expect(m.up().contains(.holdEnd))
    replacement.holdWhilePressed = false
    b.updateAction(replacement, for: .click)
    #expect(b.holdAction == nil && b.actions[.doubleClick] == hidden)
    replacement.holdWhilePressed = true
    b.updateAction(replacement, for: .click)
    #expect(b.holdAction == nil)
}

@Test func pendingWheelStraddlesDeadline() {
    for released in [1.445, 1.455, 1.47] {
        let p = OrderProbe()
        p.core.config.buttons[0].actions[.longPress] = .init(kind: .back)
        p.core.config.buttons[0].wheel = .horizontal
        p.button(true, 0)
        var ordinary = 0
        for t in [1.449, 1.451, 1.459] {
            let verdict = p.core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false, now: t+1,
                                        stamp: .init(event: t, device: 7, received: t+1)) {
                { _ in ordinary += 1 }
            }
            #expect(verdict == .swallow)
        }
        p.core.button(5, down: false, stamp: .init(event: released, device: 7, received: 2.47))
        let inside = released == 1.445 ? 0 : released == 1.455 ? 2 : 3
        let expected: [RecordingOutput.Call] = inside == 0 ? [.perform(.shortcut, 5)] :
            Array(repeating: .smooth(0, 1), count: inside)
        #expect(p.finish() == expected)
        #expect(ordinary == 3 - inside)
    }
}

@Test func modifierAndButtonZoomUseSameInterval() {
    for modifier in [false, true] {
        let p = OrderProbe()
        p.core.config.scroll.zoomEnabled = true
        if !modifier { p.button(true, 0) }
        for ms in [0, 1, 59, 60, 119, 120] {
            let t = 1 + Double(ms) / 1000
            let verdict = p.core.scroll(vertical: 1, horizontal: 0,
                flags: modifier ? ModifierSet.command.rawValue : 0, isContinuous: false, now: t,
                stamp: .init(event: t, device: 7, received: t + 1)) {
                { _ in Issue.record("間引いた入力の再送") }
            }
            #expect(verdict == .swallow)
        }
        if !modifier { p.core.button(5, down: false, stamp: .init(event: 1.13, device: 7, received: 2.13)) }
        #expect(p.finish() == Array(repeating: .zoom(1), count: 3))
    }
}

@Test func stopDiscardsZoomBurstAndLimiter() {
    let p = OrderProbe()
    p.button(true, 0)
    p.wheel(1.001, 2.001)
    p.timers.fireWheelTimers()
    p.wheel(1.002, 2.002)
    _ = p.core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
    #expect(p.finish() == [.zoom(1)])
    #expect(!p.core.hasPendingInput)
    p.button(true, 1)
    p.wheel(1.009, 2.009)
    p.button(false, 1)
    #expect(p.finish() == [.zoom(1), .zoom(1)])
}

@Test func zoomUsesPhysicalIntervalIncludingDeferredModifier() {
    for route in ["button", "modifier", "deferredModifier"] {
        for (physical, arrival) in [(50, 60), (60, 50)] {
            let p = OrderProbe()
            p.core.config.scroll.zoomEnabled = true
            let start = arrival == 50 ? 2.011 : 2.001
            let flags = route == "button" ? 0 : ModifierSet.command.rawValue
            if route == "button" { p.button(true, 0) }
            for i in 0...1 {
                let t = Double(1001 + i * physical) / 1000
                let r = start + Double(i * arrival) / 1000
                if route == "deferredModifier" {
                    p.core.button(5, down: true, stamp: .init(event: t - 0.002, device: 7, received: r - 0.001))
                }
                let verdict = p.core.scroll(vertical: 1, horizontal: 0, flags: flags, isContinuous: false,
                                            now: r, stamp: .init(event: t, device: 7, received: r)) {
                    { _ in Issue.record("ズームが通常スクロールに漏れた") }
                }
                #expect(verdict == .swallow)
                if route == "deferredModifier" {
                    p.core.button(5, down: false, stamp: .init(event: t - 0.001, device: 7, received: r + 0.001))
                }
                p.timers.fireWheelTimers()
            }
            if route == "button" {
                p.core.button(5, down: false, stamp: .init(event: 1.07, device: 7, received: 2.07))
            }
            let zooms = p.finish().filter { if case .zoom = $0 { return true }; return false }
            #expect(zooms == Array(repeating: .zoom(1), count: physical == 60 ? 2 : 1), "\(route) \(physical)")
        }
    }
}

@Test func horizontalWheelBatchPreservesBothInsideSamples() {
    let p = OrderProbe()
    p.core.config.buttons[0].wheel = .horizontal
    p.button(true, 0)
    var replayed: [Int] = []
    for (index, t) in [1.003, 1.006, 1.004].enumerated() {
        let value = index + 1
        let verdict = p.core.scroll(vertical: Double(value), horizontal: 0, flags: 0, isContinuous: false,
                                    now: 2.004, stamp: .init(event: t, device: 7, received: 2.004)) {
            { result in
                #expect(result == .pass)
                replayed.append(value)
            }
        }
        #expect(verdict == .swallow)
    }
    p.button(false, 0)
    #expect(p.finish() == [.smooth(0, 1), .smooth(0, 3)])
    #expect(replayed == [2])
}

@Test func zoomClockFallbackAndDirectionBoundary() {
    for modifier in [true, false] {
        for missing in 0..<4 {
            for gap in [59_999_999, 60_000_000, 60_000_001] {
                let p = OrderProbe()
                p.core.config.scroll.zoomEnabled = true
                if !modifier { p.button(true, 0) }
                for i in 0...1 {
                    let event = Double(1_001_000_000 + i * gap) / 1e9
                    let arrival = Double(2_001_000_000 + i * gap) / 1e9
                    let stamp = InputStamp(event: missing & (1 << i) == 0 ? event : nil,
                                           device: 7, received: arrival)
                    let verdict = p.core.scroll(vertical: i == 0 ? 1 : -1, horizontal: 0,
                                                flags: modifier ? ModifierSet.command.rawValue : 0,
                                                isContinuous: false, now: arrival, stamp: stamp) {
                        { _ in Issue.record("間引いた入力が再送された") }
                    }
                    #expect(verdict == .swallow)
                    p.timers.fireWheelTimers()
                }
                if !modifier {
                    p.core.button(5, down: false, stamp: .init(event: 1.1, device: 7, received: 2.1))
                }
                #expect(p.finish() == (gap < 60_000_000 ? [.zoom(1)] : [.zoom(1), .zoom(-1)]))
            }
        }
    }
}

@Test func zoomStopAndObservationAcrossRoutes() {
    for observe in [false, true] {
        for modifier in [false, true] {
            let p = OrderProbe()
            var c = p.core.config
            c.scroll.zoomEnabled = true
            let core = EventCore(config: c, mayChangeEvents: !observe, output: p.out, schedule: p.timers.scheduler)
            core.onEmergencyStop = {}
            for i in 0...1 {
                let t = 1 + Double(i) * 0.01
                if !modifier { core.button(5, down: true, stamp: .init(event: t, device: 7, received: t + 1)) }
                let verdict = core.scroll(vertical: 1, horizontal: 0,
                                          flags: modifier ? ModifierSet.command.rawValue : 0,
                                          isContinuous: false, now: t + 1.001,
                                          stamp: .init(event: t + 0.001, device: 7, received: t + 1.001)) {
                    #expect(!observe)
                    return { _ in Issue.record("停止後に再送された") }
                }
                #expect(verdict == (observe ? .pass : .swallow))
                p.timers.fireWheelTimers()
                if !modifier {
                    _ = core.scroll(vertical: 1, horizontal: 0, flags: 0, isContinuous: false,
                                    now: t + 1.002, stamp: .init(event: t + 0.002, device: 7, received: t + 1.002))
                }
                _ = core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd)
                #expect(!core.hasPendingInput && p.timers.count == 0)
            }
            #expect(p.finish() == (observe ? [] : [.zoom(1), .zoom(1)]))
        }
    }
}

@Test func clearingShortcutPreservesPressModeAndDormantConditions() throws {
    for hidden in [false, true] {
        var c = AppConfig()
        var b = ButtonConfig(buttonNumber: 5, actions: [
            .click: .init(kind: .shortcut, shortcut: cmdSlashKey, holdWhilePressed: true)
        ])
        if hidden {
            b.actions[.doubleClick] = .init(kind: .shortcut, shortcut: cmdSlashKey)
            b.actions[.dragRight] = .init(kind: .back)
        }
        let original = b
        var edit = try #require(b.actions[.click])
        edit.shortcut = nil
        b.updateAction(edit, for: .click)
        c.buttons = [b]
        var store: [String: Data] = [:]
        try ConfigStore.save(c) { store[$1] = $0 }
        let restored = try #require(ConfigStore.read { store[$0] })
        var empty = try #require(restored.button(5))
        #expect(empty.actions[.click]?.holdWhilePressed == true)
        #expect(empty.holdAction == nil && !empty.hasAnyAction)
        #expect(!empty.canAdd(.longPress))
        let out = RecordingOutput(), timers = ManualTimers()
        let core = EventCore(config: restored, mayChangeEvents: true, output: out, schedule: timers.scheduler)
        #expect(core.buttonEventVerdict(5) == .pass)
        for _ in 0..<2 {
            core.button(5, down: true)
            core.button(5, down: false)
        }
        core.button(5, down: true)
        #expect(core.moved(dx: 80, dy: 0, draggingButton: 5) == .pass)
        core.button(5, down: false)
        timers.fireAll()
        #expect(out.changingCalls.isEmpty && !core.hasPendingInput)

        var deleted = empty
        deleted.updateAction(nil, for: .click)
        #expect(deleted.actions[.click] == nil && deleted.canAdd(.click))
        #expect(deleted.hasAnyAction == hidden)
        #expect(deleted.actions[.doubleClick] == original.actions[.doubleClick])

        var replacement = try #require(empty.actions[.click])
        replacement.shortcut = f19AllMods
        empty.updateAction(replacement, for: .click)
        var direct = original
        var recorded = try #require(original.holdAction)
        recorded.shortcut = f19AllMods
        direct.updateAction(recorded, for: .click)
        #expect(direct.holdAction?.shortcut == f19AllMods)
        #expect(empty == direct)
        #expect(empty.actions[.doubleClick] == original.actions[.doubleClick])
        #expect(empty.actions[.dragRight] == original.actions[.dragRight])
        core.config.buttons = [empty]
        core.button(5, down: true)
        #expect(core.heldShortcuts[5] == f19AllMods)
        core.button(5, down: false)
        #expect(pressedKeys(after: out.keyEvents).isEmpty && timers.count == 0)
    }
}

@Test func tapPairsAcrossRecordingAndClearing() {
    for startsEmpty in [true, false] {
        for observe in [false, true] {
            var c = AppConfig()
            var b = ButtonConfig(buttonNumber: 5)
            var a = ActionConfig(kind: .shortcut, shortcut: startsEmpty ? nil : cmdSlashKey, holdWhilePressed: true)
            b.actions[.click] = a
            b.actions[.doubleClick] = .init(kind: .back)
            c.buttons = [b]
            let out = RecordingOutput(), timers = ManualTimers()
            let core = EventCore(config: c, mayChangeEvents: !observe, output: out, schedule: timers.scheduler)
            let expected: TapVerdict = startsEmpty || observe ? .pass : .swallow
            #expect(core.buttonEventVerdict(5, down: true, eventNumber: 77) == expected)
            core.button(5, down: true)
            a.shortcut = startsEmpty ? cmdSlashKey : nil
            b.updateAction(a, for: .click)
            core.config.buttons = [b]
            #expect(core.buttonEventVerdict(5, down: false, eventNumber: 77) == expected)
            core.button(5, down: false)
            timers.fireAll()
            #expect(pressedKeys(after: out.keyEvents).isEmpty && !core.hasPendingInput)
            if startsEmpty || observe { #expect(out.changingCalls.isEmpty) }
            let next: TapVerdict = startsEmpty && !observe ? .swallow : .pass
            #expect(core.buttonEventVerdict(5, down: true, eventNumber: 78) == next)
            #expect(core.buttonEventVerdict(5, down: false, eventNumber: 78) == next)
        }
    }
}

@Test func tapPairsUseButtonAndEventNumber() {
    let p = OrderProbe()
    let core = p.core
    func tap(_ button: Int, _ down: Bool, _ id: Int64) -> TapVerdict {
        core.buttonEventVerdict(button, down: down, eventNumber: id)
    }
    #expect(tap(5, false, 12) == .pass)
    #expect(tap(5, true, 12) == .swallow)
    #expect(tap(4, true, 12) == .pass)
    core.config.buttons = [ButtonConfig(buttonNumber: 4, actions: [.click: .init(kind: .back)])]
    #expect(tap(5, true, 13) == .pass)
    #expect(tap(4, true, 13) == .swallow)
    #expect(tap(4, false, 12) == .pass)
    #expect(tap(5, false, 13) == .pass)
    #expect(tap(4, false, 13) == .swallow)
    #expect(tap(5, false, 12) == .swallow)
    #expect(tap(5, false, 12) == .pass)
    #expect(!core.hasPendingInput)
    // 解除の欠落後にイベント番号が再利用されても、新しい押下を優先する。
    #expect(tap(4, true, 0) == .swallow)
    core.config.buttons = []
    #expect(tap(4, true, 0) == .pass)
    #expect(tap(4, false, 0) == .pass)
    #expect(!core.hasPendingInput)
}

@Test func tapPairCaptureDisableAndStop() {
    for observe in [true, false] {
        let p = OrderProbe()
        let core = EventCore(config: p.core.config, mayChangeEvents: !observe,
                             output: p.out, schedule: p.timers.scheduler)
        let managed: TapVerdict = observe ? .pass : .swallow
        core.captureHandler = { _ in }
        #expect(core.buttonEventVerdict(4, down: true, eventNumber: 1) == managed)
        core.captureHandler = nil
        #expect(core.buttonEventVerdict(4, down: false, eventNumber: 1) == managed)
        #expect(core.buttonEventVerdict(5, down: true, eventNumber: 2) == managed)
        core.config.enabled = false
        #expect(core.buttonEventVerdict(5, down: true, eventNumber: 3) == .pass)
        #expect(core.buttonEventVerdict(5, down: false, eventNumber: 2) == managed)
        core.config.enabled = true
        #expect(core.buttonEventVerdict(5, down: false, eventNumber: 3) == .pass)
        for emergency in [false, true] {
            #expect(core.buttonEventVerdict(5, down: true, eventNumber: 4) == managed)
            #expect(core.hasPendingInput == !observe)
            if emergency {
                var stopped = false
                core.onEmergencyStop = { stopped = true }
                #expect(core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd) == managed)
                #expect(stopped)
            } else {
                core.releaseEverything()
            }
            #expect(!core.hasPendingInput)
            #expect(core.buttonEventVerdict(5, down: false, eventNumber: 4) == .pass)
        }
        #expect(p.finish().isEmpty)
    }
}

@Test(arguments: [true, false]) func overlappingHoldOwners(hid: Bool) {
    for reverse in [false, true] {
        for observe in [false, true] {
            var c = AppConfig()
            var b = ButtonConfig(buttonNumber: 5)
            b.actions[.click] = .init(kind: .shortcut, shortcut: nil, holdWhilePressed: true)
            c.buttons = [b]
            let out = RecordingOutput(), timers = ManualTimers()
            let core = EventCore(config: c, mayChangeEvents: !observe, output: out, schedule: timers.scheduler)
            func edge(_ id: Int64, _ down: Bool, _ time: Double) {
                let expected: TapVerdict = observe || id == 7 ? .pass : .swallow
                #expect(core.buttonEventVerdict(5, down: down, eventNumber: id) == expected)
                core.button(5, down: down, stamp: InputStamp(event: time, device: hid ? UInt(id) : nil),
                            eventNumber: hid ? nil : id)
            }
            edge(7, true, 1)
            b.actions[.click]?.shortcut = f19AllMods
            core.config.buttons = [b]
            edge(8, true, 1.1)
            let count = out.keyEvents.count
            #expect(observe || count > 0)
            edge(reverse ? 8 : 7, false, 1.2)
            #expect((core.heldShortcuts[5] != nil) == (!observe && !reverse))
            #expect(out.keyEvents.count == (reverse ? count * 2 : count))
            edge(reverse ? 7 : 8, false, 1.3)
            timers.fireAll()
            #expect(out.keyEvents.count == count * 2 && pressedKeys(after: out.keyEvents).isEmpty)
            #expect(!core.hasPendingInput)
            if observe { #expect(out.changingCalls.isEmpty) }
        }
    }
}

@Test(arguments: [true, false]) func holdReleaseSafety(hid: Bool) {
    enum Stop: CaseIterable { case interruption, emergency, disable, edit, timeout, unknown }
    for stop in Stop.allCases {
        var c = AppConfig()
        var b = ButtonConfig(buttonNumber: 5)
        b.actions[.click] = .init(kind: .shortcut, shortcut: f19AllMods, holdWhilePressed: true)
        c.buttons = [b]
        let out = RecordingOutput(), timers = ManualTimers()
        let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
        func edge(_ id: Int64, _ down: Bool, _ time: Double) {
            core.button(5, down: down, stamp: InputStamp(event: time, device: hid ? UInt(id) : nil),
                        eventNumber: hid ? nil : id)
        }
        edge(7, true, 1)
        let count = out.keyEvents.count
        edge(8, true, 1.1)
        edge(8, false, 1.2)
        #expect(count > 0 && out.keyEvents.count == count)
        switch stop {
        case .interruption: core.releaseEverything()
        case .emergency:
            core.onEmergencyStop = {}
            #expect(core.keyDown(keyCode: EmergencyStop.keyCode, flags: ctrlOptCmd) == .swallow)
        case .disable:
            core.config.enabled = false
            core.config.enabled = true
        case .edit:
            core.config.buttons = []
            core.config.buttons = [b]
        case .timeout:
            timers.fireAll()
            edge(7, false, 1.5)
        case .unknown: core.button(5, down: false)
        }
        #expect(out.keyEvents.count == count * 2 && pressedKeys(after: out.keyEvents).isEmpty)
        #expect(!core.hasPendingInput)
        edge(8, true, 2)
        edge(8, false, 1.9)
        #expect(core.heldShortcuts[5] == f19AllMods && out.keyEvents.count == count * 3)
        edge(7, false, 2.1)
        // 中断・非常停止で記録を破棄、または上限後に解除済みなら7は未知番号。
        if !hid && [.interruption, .emergency, .timeout, .unknown].contains(stop) {
            #expect(core.heldShortcuts.isEmpty && out.keyEvents.count == count * 4)
        } else {
            #expect(core.heldShortcuts[5] == f19AllMods && out.keyEvents.count == count * 3)
        }
        edge(8, false, 2.2)
        edge(8, false, 2.3)
        #expect(out.keyEvents.count == count * 4 && pressedKeys(after: out.keyEvents).isEmpty)
        #expect(!core.hasPendingInput)
    }
}

@Test func staleUpDoesNotConsumeReusedTapNumber() {
    let p = OrderProbe()
    #expect(p.core.buttonEventVerdict(5, down: true, eventNumber: 7, stamp: .init(event: 2)) == .swallow)
    #expect(p.core.buttonEventVerdict(5, down: false, eventNumber: 7, stamp: .init(event: 1)) == .pass)
    #expect(p.core.buttonEventVerdict(5, down: false, eventNumber: 7, stamp: .init(event: 3)) == .swallow)
}

@Test func fallbackUnknownReleaseAndRouteChange() {
    for observe in [false, true] {
        for switchRoute in [false, true] {
            var c = AppConfig()
            var b = ButtonConfig(buttonNumber: 5)
            b.actions[.click] = .init(kind: .shortcut, shortcut: f19AllMods, holdWhilePressed: true)
            c.buttons = [b, ButtonConfig(buttonNumber: 4, actions: [.click: .init(kind: .back)])]
            let out = RecordingOutput(), timers = ManualTimers()
            let core = EventCore(config: c, mayChangeEvents: !observe, output: out, schedule: timers.scheduler)
            core.button(5, down: true, stamp: .init(event: 1), eventNumber: 7)
            let count = out.keyEvents.count
            #expect(observe || count > 0)
            if switchRoute {
                core.button(4, down: true, stamp: .init(event: 1.1), eventNumber: 8)
                core.button(4, down: false, stamp: .init(event: 1.2), eventNumber: 8)
                let commands = PermissionPolicy.commands(accessibility: true, inputMonitoring: true,
                                                        tapRunning: true, hidRunning: false)
                #expect(commands == [.startHID])
                for command in commands {
                    if command == .releaseAll { core.releaseEverything() }
                    if command == .startHID {
                        for opened in [false, false, true] {
                            #expect(core.hasPendingInput)
                            PermissionPolicy.activateHID(opened: opened, releaseFallback: core.releaseEverything) {
                                #expect(opened && !core.hasPendingInput)
                            }
                        }
                    }
                }
            } else {
                core.button(5, down: false, stamp: .init(event: 0.9), eventNumber: 9)
                #expect(out.keyEvents.count == count)
                core.button(5, down: false, stamp: .init(event: 1.2), eventNumber: 9)
            }
            #expect(!core.hasPendingInput && timers.count == 0)
            #expect(out.keyEvents.count == count * 2 && pressedKeys(after: out.keyEvents).isEmpty)
            timers.fireAll()
            core.button(5, down: false, eventNumber: 7)
            #expect(out.keyEvents.count == count * 2)
            #expect(!out.calls.contains(.perform(.back, 4)))
            if observe { #expect(out.changingCalls.isEmpty) }
        }
    }
}

@Test func fallbackBoundAndReusedNumber() {
    var c = AppConfig()
    var b = ButtonConfig(buttonNumber: 5)
    b.actions[.click] = .init(kind: .shortcut, shortcut: cmdSlashKey, holdWhilePressed: true)
    c.buttons = [b]
    let out = RecordingOutput(), timers = ManualTimers()
    let core = EventCore(config: c, mayChangeEvents: true, output: out, schedule: timers.scheduler)
    for id in 1...65 { core.button(5, down: true, stamp: .init(event: 1), eventNumber: Int64(id)) }
    core.button(5, down: true, stamp: .init(event: 2), eventNumber: 65)
    core.button(5, down: false, stamp: .init(event: 1.5), eventNumber: 65)
    core.button(5, down: false, stamp: .init(event: 2.1), eventNumber: 65)
    core.button(5, down: false, stamp: .init(event: 2.2), eventNumber: 2)
    #expect(core.heldShortcuts[5] == cmdSlashKey)
    core.button(5, down: false, stamp: .init(event: 2.3), eventNumber: 1)
    #expect(pressedKeys(after: out.keyEvents).isEmpty && timers.count == 0)
}

@Test func failedHIDRetriesPreserveFallback() {
    for observe in [false, true] {
        var c = AppConfig()
        c.maxHoldDuration = 10
        c.buttons = [ButtonConfig(buttonNumber: 5, actions: [.click: .init(kind: .shortcut, shortcut: cmdSlashKey, holdWhilePressed: true)]),
                     ButtonConfig(buttonNumber: 4, actions: [.click: .init(kind: .back)])]
        let out = RecordingOutput(), timers = ManualTimers()
        let core = EventCore(config: c, mayChangeEvents: !observe, output: out, schedule: timers.scheduler)
        core.button(5, down: true, stamp: .init(event: 0), eventNumber: 5)
        let count = out.keyEvents.count
        #expect(observe || count > 0)
        for second in stride(from: 2, through: 8, by: 2) {
            if second == 2 {
                core.button(4, down: true, stamp: .init(event: 1.95), eventNumber: 4)
                core.button(4, down: false, stamp: .init(event: 1.99), eventNumber: 4)
            }
            let commands = PermissionPolicy.commands(accessibility: true, inputMonitoring: true,
                                                     tapRunning: true, hidRunning: false)
            for command in commands {
                if command == .releaseAll { core.releaseEverything() }
                if command == .startHID {
                    PermissionPolicy.activateHID(opened: false, releaseFallback: core.releaseEverything) {
                        Issue.record("開始失敗時にHIDへ切り替わった")
                    }
                }
            }
            timers.fireWheelTimers()
            #expect(timers.delays == [10])
            #expect(out.keyEvents.count == count)
        }
        timers.fireAll()
        #expect(out.keyEvents.count == count * 2 && pressedKeys(after: out.keyEvents).isEmpty)
        #expect(out.calls.filter { $0 == .perform(.back, 4) }.count == (observe ? 0 : 1))
        if observe { #expect(out.changingCalls.isEmpty) }
    }
}
