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
    #expect(m.down() == [.holdBegin])
    #expect(m.down() == [])            // 重複した「押した」は無視
    #expect(m.drag(dx: 500, dy: 0) == [])
    #expect(m.up() == [.holdEnd])
    #expect(m.state == .idle)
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
