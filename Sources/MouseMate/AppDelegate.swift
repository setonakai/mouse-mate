import AppKit
import Combine
import MouseCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let state = AppState()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var permissionWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var signalSources: [DispatchSourceSignal] = []
    private let mode = AppState.mode
    private var observationWindow: NSWindow?
    private var trialOverlay: TrialOverlay?
    private var trialTimer: Timer?
    /// お試し・観察の止め方（時間切れ・⌃⌥⌘S・メニュー）を 1 か所にまとめたもの（MouseCore。単体テストあり）
    private var session: TrialSession?
    private lazy var hotKey = EmergencyHotKey { [weak self] in self?.session?.stop(.emergencyKey) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // すでに動いているときは 2 つ目を起動しない
        let mine = Bundle.main.bundleIdentifier ?? ""
        // 本番とお試し用のどちらかがすでに動いていれば起動しない（二重に反応しないように）
        let others = (AppState.allBundleIDs + [mine]).flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        if !AppState.isTestMode, !mine.isEmpty,
           others.contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            if mode != .normal {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "MouseMate がすでに動いています"
                alert.informativeText = "二重に反応しないよう、\(mode.title)は起動しません。動いている MouseMate をメニューバーから終了してから、もう一度開いてください。"
                alert.runModal()
            }
            NSApp.terminate(nil)
            return
        }

        // kill などで終了させられたときも、押しっぱなしのキーを離してから終わる
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.state.engine.stop()
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }

        setupStatusItem()
        state.registerLoginItemOnFirstLaunch()
        if mode != .normal {
            var duration = mode == .trial ? RunMode.trialDuration : TimeInterval.infinity  // 観察モードは時間切れなし
            if mode == .trial, AppState.isTestMode,
               let s = ProcessInfo.processInfo.environment["MVB_TRIAL_SECONDS"], let d = Double(s) {
                duration = d
            }
            session = TrialSession(start: ProcessInfo.processInfo.systemUptime, duration: duration) { [weak self] _ in
                self?.finishStop()
            }
            // 非常停止キー: イベントタップでキーボードを見張る（押し続けのキーは EventCore がその場で全部離す）。
            // 終了処理はタップの外（次の周回）で行う。
            state.engine.emergencyStopKeyCode = EmergencyHotKey.stopKeyCode
            state.engine.onEmergencyStop = { [weak self] in
                DispatchQueue.main.async { self?.session?.stop(.emergencyKey) }
            }
        }
        state.startEngineIfPossible()
        state.startPolling()

        switch mode {
        case .observe:
            // 観察モード: 読むだけ。アクセシビリティは求めず、観察の窓を出す（入力監視の案内も窓の中）。
            // ⌃⌥⌘S はホットキーとして登録しない（ほかのアプリにもそのまま届く）。止めるのはキーボードの見張りで行う。
            openObservationWindow()
        case .trial:
            hotKey.register()
            startTrialTimer()
            if !state.requiredPermissionsGranted && !AppState.isTestMode { showPermissionWindow() }
        case .normal:
            if !state.requiredPermissionsGranted && !AppState.isTestMode { showPermissionWindow() }
        }

        if AppState.isTestMode, ProcessInfo.processInfo.environment["MVB_OPEN_SETTINGS"] == "1" {
            openSettings()
        }

        // 状態が変わったらメニューバーのアイコンを更新する
        state.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }
            .store(in: &cancellables)
        // 許可がそろったら案内を自動で閉じる
        state.$inputMonitoringGranted.combineLatest(state.$accessibilityGranted)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async {
                    if self?.state.requiredPermissionsGranted == true { self?.permissionWindow?.close() }
                }
            }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 押し続けのキーは必ずすべて離してから終わる
        state.engine.stop()
        hotKey.unregister()
    }

    // MARK: - 観察モード・お試しモード

    /// メニューの「今すぐ止める」・観察の窓の「やめる」
    @objc private func stopNow() {
        if let session {
            session.stop(.menu)
        } else {
            finishStop()
        }
    }

    /// 止める処理の本体（TrialSession から 1 回だけ呼ばれる）: キーを全部離してから終了する。
    private func finishStop() {
        trialTimer?.invalidate()
        state.engine.stop()   // EventCore.releaseEverything で押し続けのキーと修飾キーを全部離す
        hotKey.unregister()
        NSApp.terminate(nil)
        // 何かの理由で通常の終了が進まなくても、0.5 秒後には必ず終わる（キーはすでに離してある）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }

    private func startTrialTimer() {
        guard let session else { return }
        let overlay = TrialOverlay()
        trialOverlay = overlay
        overlay.show(remaining: session.remaining(now: ProcessInfo.processInfo.systemUptime))
        trialTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let session = self.session else { return }
            let now = ProcessInfo.processInfo.systemUptime
            session.tick(now: now)
            if !session.isStopped {
                self.trialOverlay?.show(remaining: session.remaining(now: now))
            }
        }
        RunLoop.main.add(trialTimer!, forMode: .common)
    }

    private func openObservationWindow() {
        if observationWindow == nil {
            let view = ObservationView(state: state, stop: { [weak self] in self?.stopNow() },
                                       openSettings: { [weak self] in self?.openSettings() })
            let w = NSPanel(contentViewController: NSHostingController(rootView: view))
            w.title = "MouseMate 観察モード"
            w.styleMask = [.titled, .closable, .utilityWindow]
            w.level = .floating
            w.isReleasedWhenClosed = false
            w.hidesOnDeactivate = false
            if let f = NSScreen.main?.visibleFrame {
                w.setFrameOrigin(NSPoint(x: f.maxX - w.frame.width - 20, y: f.maxY - w.frame.height - 20))
            }
            observationWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        observationWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - メニューバー

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let needsPermission = !state.requiredPermissionsGranted
        let name: String
        if mode == .observe {
            name = "eye"
        } else if mode == .trial {
            name = "testtube.2"
        } else if needsPermission {
            name = "exclamationmark.triangle"
        } else if state.config.enabled {
            name = "computermouse.fill"
        } else {
            name = "computermouse"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "MouseMate")
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = !state.config.enabled
        button.toolTip = mode.title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        state.refreshPermissions()

        let status: String
        if !state.requiredPermissionsGranted {
            status = "⚠︎ 許可が足りません"
        } else if mode == .observe {
            status = "観察中（何も変更しません）"
        } else if mode == .trial {
            status = TrialCountdown.label(remaining: session?.remaining(now: ProcessInfo.processInfo.systemUptime) ?? 0)
        } else if !state.config.enabled {
            status = "停止中"
        } else {
            status = "動作中"
        }
        let statusItem = NSMenuItem(title: "\(mode.title)：\(status)", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        if mode != .normal {
            let stop = NSMenuItem(title: "今すぐ止める（\(EmergencyStop.label)）", action: #selector(stopNow), keyEquivalent: "")
            stop.target = self
            menu.addItem(stop)
        }
        if mode == .observe {
            let obs = NSMenuItem(title: "観察の窓を開く", action: #selector(openObservationFromMenu), keyEquivalent: "")
            obs.target = self
            menu.addItem(obs)
        }
        if let app = Permissions.conflictingAppRunning {
            let warn = NSMenuItem(title: "⚠︎「\(app)」も動いています（二重に反応することがあります）", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
        }
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "有効にする", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        toggle.state = state.config.enabled ? .on : .off
        menu.addItem(toggle)

        let settings = NSMenuItem(title: "設定を開く…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let perm = NSMenuItem(title: "許可の確認…", action: #selector(openPermissions), keyEquivalent: "")
        perm.target = self
        menu.addItem(perm)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func toggleEnabled() {
        state.config.enabled.toggle()
        updateIcon()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(state: state)))
            w.title = "MouseMate の設定"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 780, height: 620))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openObservationFromMenu() {
        openObservationWindow()
    }

    @objc private func openPermissions() {
        showPermissionWindow()
    }

    private func showPermissionWindow() {
        if permissionWindow == nil {
            let view = PermissionView(state: state, relaunch: { [weak self] in self?.relaunch() },
                                      close: { [weak self] in self?.permissionWindow?.close() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "MouseMate：許可のお願い"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            permissionWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        permissionWindow?.makeKeyAndOrderFront(nil)
    }

    private func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // 同じモードで開き直す（お試しモードは残り時間がリセットされる）
        p.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\" --args \"$@\"", path] + mode.launchArguments
        try? p.run()
        NSApp.terminate(nil)
    }

    @objc private func quit() {
        state.engine.stop()
        NSApp.terminate(nil)
    }
}
