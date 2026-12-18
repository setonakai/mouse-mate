import AppKit
import Combine
import MouseCore
import ServiceManagement

/// 設定の保存・読み込みと、画面に出す状態をまとめる。
final class AppState: ObservableObject {
    static let configKey = "config.v1"

    /// 動作確認用（MVB_TEST_MODE=1）。設定は別の場所に置き、ログイン項目は触らず、HID を使わない。
    static let isTestMode = ProcessInfo.processInfo.environment["MVB_TEST_MODE"] == "1"
    static let defaults: UserDefaults = isTestMode
        ? (UserDefaults(suiteName: "io.github.setonakai.MouseMate.test") ?? .standard)
        : .standard

    @Published var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            save()
            engine.config = config
        }
    }
    @Published var lastButtonSeen: Int?
    @Published var capturing = false
    @Published var accessibilityGranted = Permissions.accessibility
    @Published var inputMonitoringGranted = Permissions.inputMonitoring
    @Published var engineRunning = false
    @Published var conflictingApp: String?
    @Published var launchAtLogin = false

    let engine: EventEngine
    private var pollTimer: Timer?

    init() {
        Self.migrateFromOldName()
        let loaded: AppConfig
        if let data = Self.defaults.data(forKey: Self.configKey),
           let c = try? JSONDecoder().decode(AppConfig.self, from: data) {
            loaded = c
        } else {
            loaded = AppConfig()
        }
        config = loaded
        engine = EventEngine(config: loaded, useHID: !Self.isTestMode)
        engine.onButtonSeen = { [weak self] n in
            DispatchQueue.main.async { self?.lastButtonSeen = n }
        }
        refreshLoginItem()
    }

    /// 旧名「MouseVoiceButton」のときの設定があれば、初回だけ引き継ぐ。
    private static func migrateFromOldName() {
        guard !isTestMode, defaults.data(forKey: configKey) == nil,
              let old = UserDefaults(suiteName: "io.github.setonakai.MouseVoiceButton"),
              let data = old.data(forKey: configKey) else { return }
        defaults.set(data, forKey: configKey)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(config) {
            Self.defaults.set(data, forKey: Self.configKey)
        }
    }

    // MARK: - 動作の開始と許可の見張り

    func startEngineIfPossible() {
        refreshPermissions()
        applyPermissionPolicy()
        engineRunning = engine.isTapRunning
    }

    /// 許可の状態を定期的に確かめ、そろったら自動で動き始める。
    func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refreshPermissions()
            self.applyPermissionPolicy()
            self.engineRunning = self.engine.isTapRunning
            self.conflictingApp = Permissions.conflictingAppRunning
        }
        conflictingApp = Permissions.conflictingAppRunning
    }

    /// 許可が増えたら動かし、途中で外されたら（押しっぱなしのキーを離してから）止める。
    func applyPermissionPolicy() {
        let commands = PermissionPolicy.commands(
            accessibility: accessibilityGranted, inputMonitoring: inputMonitoringGranted,
            tapRunning: engine.isTapRunning, hidRunning: engine.isHIDRunning)
        for c in commands {
            switch c {
            case .releaseAll: engine.releaseEverything()
            case .stopHID: engine.stopHID()
            case .stopTap: engine.stopTap()
            case .startTap: engine.startTap()
            case .startHID: engine.startHID()
            }
        }
    }

    func refreshPermissions() {
        let a = Permissions.accessibility
        let i = Permissions.inputMonitoring
        if a != accessibilityGranted { accessibilityGranted = a }
        if i != inputMonitoringGranted { inputMonitoringGranted = i }
    }

    // MARK: - ボタンの追加

    func beginCapture() {
        capturing = true
        engine.captureHandler = { [weak self] number in
            DispatchQueue.main.async { self?.finishCapture(number) }
        }
    }

    func cancelCapture() {
        capturing = false
        engine.captureHandler = nil
    }

    private func finishCapture(_ number: Int) {
        guard capturing else { return }
        cancelCapture()
        if config.button(number) == nil {
            config.buttons.append(ButtonConfig(buttonNumber: number))
            config.buttons.sort { $0.buttonNumber < $1.buttonNumber }
        }
        lastButtonSeen = number
        selectedButton = number
    }

    @Published var selectedButton: Int? = 4

    // MARK: - ログイン時に起動

    func refreshLoginItem() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("ログイン項目の変更に失敗: \(error.localizedDescription)")
        }
        refreshLoginItem()
    }

    /// 初めて起動したときだけ、ログイン時に起動するよう登録する。
    func registerLoginItemOnFirstLaunch() {
        let key = "didRegisterLoginItem"
        guard !Self.isTestMode else { return }
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        if SMAppService.mainApp.status != .enabled {
            setLaunchAtLogin(true)
        }
    }

    var loginItemNeedsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }
}
