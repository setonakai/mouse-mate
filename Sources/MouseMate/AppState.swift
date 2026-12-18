import AppKit
import Combine
import MouseCore
import ServiceManagement

/// 設定の保存・読み込みと、画面に出す状態をまとめる。
final class AppState: ObservableObject {
    static let configKey = "config.v1"

    /// 動作確認用（MVB_TEST_MODE=1）。設定は別の場所に置き、ログイン項目は触らず、HID を使わない。
    static let isTestMode = ProcessInfo.processInfo.environment["MVB_TEST_MODE"] == "1"
    /// 本番・観察モード・お試しモード（起動時の引数 --observe / --trial で決まる）
    /// お試し用アプリ（build/MouseMateTrial.app）は、引数が無くても本番としては動かさない（自動起動の登録などを防ぐ）。
    static let mode: RunMode = {
        let m = RunMode.from(arguments: CommandLine.arguments)
        if isTrialBundle && m == .normal { return .trial }
        return m
    }()
    static let isTrialBundle = (Bundle.main.bundleIdentifier ?? "").hasSuffix(".trial")
    static let allBundleIDs = ["io.github.setonakai.MouseMate", "io.github.setonakai.MouseMate.trial"]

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
    /// 観察モードで表示する「本番なら何をするか」の記録（新しいものが先頭）
    @Published var observations: [(time: Date, text: String)] = []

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
        engine = EventEngine(config: loaded, useHID: !Self.isTestMode, mayChangeEvents: Self.mode.mayChangeEvents)
        engine.onObservation = { [weak self] text in
            DispatchQueue.main.async {
                guard let self else { return }
                self.observations.insert((Date(), text), at: 0)
                if self.observations.count > 30 { self.observations.removeLast(self.observations.count - 30) }
                if Self.isTestMode { print("OBSERVE: \(text)"); fflush(stdout) }
            }
        }
        engine.onButtonSeen = { [weak self] n in
            DispatchQueue.main.async { self?.lastButtonSeen = n }
        }
        refreshLoginItem()
    }

    /// 旧名「MouseVoiceButton」のときの設定があれば、初回だけ引き継ぐ。
    /// 本番では、設定が無ければお試し用アプリで作った設定も引き継ぐ。
    private static func migrateFromOldName() {
        guard !isTestMode, !isTrialBundle, defaults.data(forKey: configKey) == nil else { return }
        for domain in ["io.github.setonakai.MouseVoiceButton", "io.github.setonakai.MouseMate.trial"] {
            if let data = UserDefaults(suiteName: domain)?.data(forKey: configKey) {
                defaults.set(data, forKey: configKey)
                return
            }
        }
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
            // 観察モードは読むだけなので、アクセシビリティは無くてよい
            accessibility: accessibilityGranted || !Self.mode.needsAccessibility, inputMonitoring: inputMonitoringGranted,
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

    /// このモードで必要な許可がそろっているか
    var requiredPermissionsGranted: Bool {
        inputMonitoringGranted && (accessibilityGranted || !Self.mode.needsAccessibility)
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
        // 観察モード・お試しモードでは、ログイン時の自動起動を一切触らない
        guard Self.mode.mayRegisterLoginItem, !Self.isTestMode else { return }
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
        guard !Self.isTestMode, Self.mode.mayRegisterLoginItem else { return }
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
