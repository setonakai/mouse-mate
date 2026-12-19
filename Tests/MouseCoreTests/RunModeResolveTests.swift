import Foundation
import Testing
@testable import MouseCore

private let trialID = RunMode.trialBundleIdentifier
private let normalID = "io.github.setonakai.MouseMate"

private func repoFile(_ path: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}

/// 直接開いたとき・macOS の「終了して再度開く」（引数なし）では、必ず観察モードになり、何も変更しない。
@Test func trialAppWithoutExplicitTrialAlwaysObserves() {
    for args in [[], ["app"], ["app", "-psn_0_12345"], ["app", "--Trial"], ["app", "trial"], ["app", "--observe"],
                 ["app", "--observe", "--trial"], ["app", "--trial", "--observe"]] {
        let mode = RunMode.resolve(arguments: args, bundleIdentifier: trialID)
        #expect(mode == .observe, "引数 \(args)")
        #expect(!mode.mayChangeEvents)
        #expect(!mode.mayRegisterLoginItem)
    }
}

@Test func trialAppStartsTrialOnlyWhenExplicit() {
    #expect(RunMode.resolve(arguments: ["app", "--trial"], bundleIdentifier: trialID) == .trial)
}

/// 「アプリを再起動」は今のモードの引数を付けて開き直すので、同じモードで続く。
@Test func relaunchKeepsMode() {
    for mode in [RunMode.trial, .observe] {
        #expect(RunMode.resolve(arguments: ["app"] + mode.launchArguments, bundleIdentifier: trialID) == mode)
    }
    #expect(RunMode.resolve(arguments: ["app"] + RunMode.normal.launchArguments, bundleIdentifier: normalID) == .normal)
}

@Test func normalAppIsUnchanged() {
    #expect(RunMode.resolve(arguments: ["app"], bundleIdentifier: normalID) == .normal)
    #expect(RunMode.resolve(arguments: ["app"], bundleIdentifier: nil) == .normal)
    #expect(RunMode.resolve(arguments: ["app", "--observe"], bundleIdentifier: normalID) == .observe)
    #expect(RunMode.resolve(arguments: ["app", "--trial"], bundleIdentifier: normalID) == .trial)
}

/// ビルドと起動のスクリプトが、上の判定の前提（お試し用の ID と --trial の指定）と合っていること。
@Test func scriptsMatchModeRules() throws {
    #expect(try repoFile("scripts/build-app.sh").contains("Set :CFBundleIdentifier \(trialID)\""))
    #expect(try repoFile("Packaging/Info.plist").contains("<string>\(normalID)</string>"))
    #expect(try repoFile("scripts/run-mode.sh").contains("--args \"--$MODE\""))
    #expect(try repoFile("試す/1_観察モード.command").contains("run-mode.sh observe"))
    #expect(try repoFile("試す/2_お試しモード.command").contains("run-mode.sh trial"))
}

@Test func guideExplainsReopenDifference() {
    let trial = PermissionGuide.forMode(.trial).relaunchNote
    #expect(trial.contains("「アプリを再起動」ならお試しモードのまま続き"))
    #expect(trial.contains("macOS の「終了して再度開く」で開き直すと、安全のため観察モード"))
    #expect(PermissionGuide.forMode(.observe).relaunchNote.contains("どちらでも観察モードのまま"))
}
