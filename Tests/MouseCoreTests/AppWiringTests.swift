import Foundation
import Testing
@testable import MouseCore

// アプリ本体（Sources/MouseMate）は、動かすと本物のマウス入力を受け取ってしまうため、テストから実行しない。
// 判断は MouseCore の関数で確かめ、本体がそれを正しく使っていることはソースを読んで確かめる。
// 本体の書き方を変えてここが落ちたら、意味が同じかを確かめてからテストを直すこと。

private let sourcesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/MouseMate")

/// 行コメントと空白をすべて除いたソース（コメントに残った文字や改行の違いに左右されないように）。
private func compactSource(_ text: String) -> String {
    text.components(separatedBy: "\n")
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined()
        .filter { !$0.isWhitespace }
}

private func source(_ file: String) throws -> String {
    compactSource(try String(contentsOf: sourcesURL.appendingPathComponent(file), encoding: .utf8))
}

/// 関数 1 つ分の中身（波かっこの対応で切り出す）。
private func body(of signature: String, in source: String) throws -> String {
    let start = try #require(source.range(of: signature + "{"), "\(signature) が見つからない")
    var depth = 1
    var end = start.upperBound
    while depth > 0, end < source.endIndex {
        if source[end] == "{" { depth += 1 }
        if source[end] == "}" { depth -= 1 }
        end = source.index(after: end)
    }
    return String(source[start.upperBound..<end])
}

private func count(_ needle: String, in text: String) -> Int {
    text.components(separatedBy: needle).count - 1
}

// MARK: - 「アプリを再起動」

/// 組み立てたコマンドを、open の代わりの「引数を書き出すだけのスクリプト」で実際に動かし、渡る引数を確かめる。
@Test func relaunchCommandPassesCurrentMode() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mousemate-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let fakeOpen = dir.appendingPathComponent("fake-open.sh")
    try "printf '%s\\n' \"$@\"\n".write(to: fakeOpen, atomically: true, encoding: .utf8)

    let appPath = "/tmp/空白 の ある/MouseMateTrial.app"   // 実在しない。開くこともない
    for (mode, flags) in [(RunMode.trial, ["--trial"]), (.observe, ["--observe"]), (.normal, [])] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = RelaunchCommand.shellArguments(bundlePath: appPath, mode: mode,
                                                     openCommand: "/bin/sh '\(fakeOpen.path)'", delay: 0)
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let received = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(received == ["-n", appPath, "--args"] + flags, "\(mode)")
    }
    // 本番で使う既定値
    #expect(RelaunchCommand.shellArguments(bundlePath: "/A.app", mode: .trial)
            == ["-c", "sleep 1; /usr/bin/open -n \"$0\" --args \"$@\"", "/A.app", "--trial"])
}

/// AppDelegate の relaunch が、今のモードを渡して上のコマンドを使っていること。
@Test func appDelegateRelaunchUsesCurrentMode() throws {
    let delegate = try source("AppDelegate.swift")
    let relaunch = try body(of: "privatefuncrelaunch()", in: delegate)
    #expect(relaunch.contains("p.arguments=RelaunchCommand.shellArguments(bundlePath:path,mode:mode)"))
    #expect(count("p.arguments", in: relaunch) == 1)   // あとから上書きしていない
    #expect(!relaunch.contains("letmode"))             // 別のモードにすり替えていない
    #expect(delegate.contains("privateletmode=AppState.mode"))
}

// MARK: - 観察モードは「読むだけ」のイベントタップ

@Test func observeModeUsesListenOnlyTap() throws {
    let engine = try source("EventEngine.swift")
    let createTap = try body(of: "privatefunccreateTap()", in: engine)
    #expect(createTap.contains("options:mayChangeEvents?.defaultTap:.listenOnly,"))
    #expect(count("options:", in: createTap) == 1)
    #expect(!createTap.contains("letmayChangeEvents"))

    // 「変えてよいか」がモードから途中で変わらずに届いていること
    #expect(!RunMode.observe.mayChangeEvents)
    #expect(try source("AppState.swift").contains("mayChangeEvents:Self.mode.mayChangeEvents)"))
    #expect(engine.contains("core=EventCore(config:config,mayChangeEvents:mayChangeEvents,"))
    #expect(engine.contains("varmayChangeEvents:Bool{core.mayChangeEvents}"))

    // イベントタップを作る場所が、ほかに無いこと
    var taps = 0
    for file in try FileManager.default.contentsOfDirectory(atPath: sourcesURL.path) where file.hasSuffix(".swift") {
        let text = try source(file)
        taps += count("tapCreate(", in: text) + count("CGEventTapCreate", in: text)
    }
    #expect(taps == 1)
}

@Test func replayedScrollSkipsTheEventTap() throws {
    let engine = try source("EventEngine.swift")
    let skip = try #require(engine.range(of: "ifevent.isSynthesizedByUs{returnUnmanaged.passUnretained(event)}"))
    let capture = try #require(engine.range(of: "guardletcopy=event.copy()else{returnnil}"))
    #expect(skip.lowerBound < capture.lowerBound)
    #expect(engine.contains("copy.markAsOurs()copy.post(tap:.cgSessionEventTap)"))
    #expect(count("copy.post(", in: engine) == 1)
}

@Test func shortcutRecordingUsesHoldPreservingUpdate() throws {
    let settings = try source("SettingsView.swift")
    #expect(settings.contains("button.updateAction(value,for:t)"))
    #expect(settings.contains("set:{action?.shortcut=$0}"))
}

@Test func tapUsesCGEventPairBeforeFallback() throws {
    let engine = try source("EventEngine.swift")
    let pair = try #require(engine.range(of: "leteventNumber=event.getIntegerValueField(.mouseEventNumber)letstamp=InputStamp(event:eventTime)verdict=core.buttonEventVerdict(number,down:down,eventNumber:eventNumber,stamp:stamp)"))
    let fallback = try #require(engine.range(of: "if!hid.isRunning{core.button(number,down:down,stamp:stamp,eventNumber:eventNumber)"))
    #expect(pair.lowerBound < fallback.lowerBound)
    #expect(engine.contains("hid.onDeviceRemoved={[weakself]inself?.releaseEverything()}"))
    #expect(engine.contains("case.tapDisabledByTimeout,.tapDisabledByUserInput:releaseEverything()"))
}

@Test func hidRegistrationFollowsSuccessfulSwitch() throws {
    let monitor = try source("HIDButtonMonitor.swift")
    let engine = try source("EventEngine.swift")
    let state = try source("AppState.swift")
    #expect(monitor.contains("precondition(Thread.isMainThread)ifisRunning{returntrue}"))
    #expect(monitor.contains("letresult=IOHIDManagerOpen(m,IOOptionBits(kIOHIDOptionsTypeNone))returnPermissionPolicy.activateHID(opened:result==kIOReturnSuccess,releaseFallback:releaseFallback){manager=misRunning=trueIOHIDManagerScheduleWithRunLoop"))
    #expect(count("IOHIDManagerScheduleWithRunLoop(", in: monitor) == 1)
    #expect(count("guardmonitor.isRunningelse{return}", in: monitor) == 2)
    #expect(monitor.contains("isRunning=falseIOHIDManagerUnscheduleFromRunLoop"))
    #expect(engine.contains("hid.start{ifself.isTapRunning{self.releaseEverything()}}"))
    #expect(state.contains("case.startHID:engine.startHID()}}ifhidRunning!=engine.isHIDRunning{hidRunning=engine.isHIDRunning}"))
}

@Test func immediateHIDSuccessAndStop() {
    var steps: [String] = []
    let started = PermissionPolicy.activateHID(opened: true, releaseFallback: {
        steps.append("release")
    }, activate: {
        steps.append("firstNotification")
    })
    #expect(started && steps == ["release", "firstNotification"])
    #expect(PermissionPolicy.commands(accessibility: true, inputMonitoring: true,
                                      tapRunning: true, hidRunning: started).isEmpty)
    #expect(PermissionPolicy.commands(accessibility: false, inputMonitoring: true,
                                      tapRunning: true, hidRunning: started) == [.releaseAll, .stopHID, .stopTap])
}

@Test func stopReleasesKeysBeforeDisconnecting() throws {
    let engine = try source("EventEngine.swift")
    let stop = try body(of: "funcstop()", in: engine)
    #expect(stop.hasPrefix("releaseEverything()"))
    let release = try body(of: "funcreleaseEverything()", in: engine)
    #expect(release.contains("core.releaseEverything()"))
}

@Test func loginChangesRequireNormalMode() throws {
    let state = try source("AppState.swift")
    let setter = try body(of: "funcsetLaunchAtLogin(_on:Bool)", in: state)
    #expect(setter.hasPrefix("guardSelf.mode.mayRegisterLoginItem,!Self.isTestModeelse{return}"))
    #expect(!RunMode.observe.mayRegisterLoginItem)
}

@Test func observationRequiresNoAccessibilityPermission() throws {
    #expect(!PermissionGuide.forMode(.observe).needsAccessibility)
    #expect(!RunMode.observe.needsAccessibility)
    let state = try source("AppState.swift")
    let policy = try body(of: "funcapplyPermissionPolicy()", in: state)
    #expect(policy.contains("accessibility:accessibilityGranted||!Self.mode.needsAccessibility,"))
    #expect(state.contains("inputMonitoringGranted&&(accessibilityGranted||!Self.mode.needsAccessibility)"))
}
