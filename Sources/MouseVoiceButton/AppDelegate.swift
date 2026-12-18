import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let state = AppState()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var permissionWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // すでに動いているときは 2 つ目を起動しない
        let mine = Bundle.main.bundleIdentifier ?? ""
        if !AppState.isTestMode, !mine.isEmpty, NSRunningApplication.runningApplications(withBundleIdentifier: mine)
            .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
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
        state.startEngineIfPossible()
        state.startPolling()

        if !Permissions.allGranted && !AppState.isTestMode {
            showPermissionWindow()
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
            .sink { [weak self] im, ax in
                if im && ax { self?.permissionWindow?.close() }
            }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.engine.stop()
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
        let needsPermission = !(state.accessibilityGranted && state.inputMonitoringGranted)
        let name: String
        if needsPermission {
            name = "exclamationmark.triangle"
        } else if state.config.enabled {
            name = "computermouse.fill"
        } else {
            name = "computermouse"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "MouseVoiceButton")
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = !state.config.enabled
        button.toolTip = "MouseVoiceButton"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        state.refreshPermissions()

        let status: String
        if !state.accessibilityGranted || !state.inputMonitoringGranted {
            status = "⚠︎ 許可が足りません"
        } else if !state.config.enabled {
            status = "停止中"
        } else {
            status = "動作中"
        }
        let statusItem = NSMenuItem(title: "MouseVoiceButton：\(status)", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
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
            w.title = "MouseVoiceButton の設定"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 780, height: 620))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openPermissions() {
        showPermissionWindow()
    }

    private func showPermissionWindow() {
        if permissionWindow == nil {
            let view = PermissionView(state: state, relaunch: { [weak self] in self?.relaunch() },
                                      close: { [weak self] in self?.permissionWindow?.close() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "MouseVoiceButton：許可のお願い"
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
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
