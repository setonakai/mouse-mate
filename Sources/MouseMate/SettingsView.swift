import MouseCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var state: AppState

    var body: some View {
        TabView {
            ButtonsTab(state: state)
                .tabItem { Label("ボタン", systemImage: "computermouse") }
            ScrollTab(state: state)
                .tabItem { Label("スクロール", systemImage: "arrow.up.and.down") }
            GeneralTab(state: state)
                .tabItem { Label("一般", systemImage: "gearshape") }
        }
        .padding()
        .frame(minWidth: 720, minHeight: 560)
    }
}

// MARK: - ボタン

private struct ButtonsTab: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "dot.radiowaves.left.and.right")
                Text("最後に押されたボタン: ")
                Text(state.lastButtonSeen.map { ButtonConfig.displayName(for: $0) } ?? "（まだありません。マウスのボタンを押すとここに出ます）")
                    .bold()
            }
            .font(.callout)

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    List(selection: $state.selectedButton) {
                        ForEach(state.config.buttons) { b in
                            VStack(alignment: .leading) {
                                Text(ButtonConfig.displayName(for: b.buttonNumber))
                                Text(summary(b)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(b.buttonNumber as Int?)
                        }
                    }
                    .frame(width: 240)
                    HStack {
                        if state.capturing {
                            Text("追加したいボタンを押してください").font(.caption)
                            Button("やめる") { state.cancelCapture() }
                        } else {
                            Button("＋ ボタンを押して追加") { state.beginCapture() }
                            Button("−") { removeSelected() }
                                .disabled(state.selectedButton == nil)
                                .help("選んでいるボタンの設定を消します（そのボタンは今までどおりの動きに戻ります）")
                        }
                    }
                }

                if let n = state.selectedButton, let index = state.config.buttons.firstIndex(where: { $0.buttonNumber == n }) {
                    ButtonDetail(button: $state.config.buttons[index])
                } else {
                    Text("左の一覧からボタンを選んでください。")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func summary(_ b: ButtonConfig) -> String {
        if let h = b.holdAction, let s = h.shortcut { return "押している間 \(s.displayString)" }
        if b.usesHoldMode { return "保持・キー未登録（元の操作）" }
        var parts = Trigger.allCases.compactMap { t -> String? in
            guard let a = b.action(for: t) else { return nil }
            let what = a.kind == .shortcut ? (a.shortcut?.displayString ?? "") : a.kind.title
            return "\(t.title): \(what)"
        }
        if let wheel = b.wheel { parts.append("ホイール：" + wheel.title) }
        if let drag = b.dragMode { parts.append("ドラッグ：" + drag.title) }
        return parts.isEmpty ? "未設定（今までどおり）" : parts.joined(separator: " / ")
    }

    private func removeSelected() {
        guard let n = state.selectedButton else { return }
        state.config.buttons.removeAll { $0.buttonNumber == n }
        state.selectedButton = state.config.buttons.first?.buttonNumber
    }
}

private struct ButtonDetail: View {
    @Binding var button: ButtonConfig

    var body: some View {
        Form {
            Section {
                Text(ButtonConfig.displayName(for: button.buttonNumber)).font(.headline)
                Text("条件ごとに1件保存します。すべて解除すると元の操作に戻ります。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("押し方と方向別の操作") {
                ForEach(Trigger.allCases.filter { button.actions[$0] != nil }, id: \.self) { t in
                    VStack(alignment: .leading) {
                        ActionRow(trigger: t, action: binding(t), canHold: button.canHold)
                            .disabled(button.usesHoldMode && t != .click)
                        HStack {
                            if !button.usesHoldMode {
                                Menu("条件を変更") {
                                    ForEach(available, id: \.self) { target in
                                        Button(target.title) {
                                            var copy = button
                                            copy.move(t, to: target)
                                            button = copy
                                        }
                                    }
                                }.disabled(available.isEmpty)
                            }
                            Button("削除") { button.updateAction(nil, for: t) }
                        }
                    }
                }
                if !button.usesHoldMode {
                    Menu("＋ 操作を追加") {
                        ForEach(available, id: \.self) { t in
                            Button(t.title) { button.actions[t] = ActionConfig(kind: .shortcut) }
                        }
                    }.disabled(available.isEmpty)
                }
            }
            if !button.usesHoldMode {
                Section("押しながらホイール・ドラッグ") {
                    Picker("ホイール", selection: $button.wheel) {
                        Text("未設定").tag(WheelAction?.none)
                        ForEach(WheelAction.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("ドラッグ", selection: $button.dragMode) {
                        Text("未設定・方向別").tag(DragAction?.none)
                        ForEach(DragAction.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }.disabled(button.actions.keys.contains { $0.isGesture })
                    Text("方向別の操作と全方向ドラッグはどちらか一方です。回転・ピンチ・履歴のスワイプは未対応です。")
                    Text("キー保持を使うにはクリック以外の条件を解除してください。長押しは指定時間で先に確定します。")
                    Text("ホイールを回すか移動がしきい値を超えると、未設定の方向でもクリックを取り消します。")
                }.font(.callout)
            } else {
                Text("「消す」はキーだけを消します。再記録まで元の操作が使え、押し方は保持のままです。「1回押す」に変えると保存済みの他の条件も有効になります。")
                    .foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity)
    }

    private var available: [Trigger] {
        Trigger.allCases.filter { button.canAdd($0) }
    }

    private func binding(_ t: Trigger) -> Binding<ActionConfig?> {
        Binding(get: { button.actions[t] }, set: { value in
            button.updateAction(value, for: t)
        })
    }
}

private struct ActionRow: View {
    let trigger: Trigger
    @Binding var action: ActionConfig?
    let canHold: Bool

    private var kindBinding: Binding<ActionKind?> {
        Binding(get: { action?.kind }, set: { new in
            if let new {
                action = ActionConfig(kind: new, shortcut: action?.shortcut, holdWhilePressed: false)
            } else {
                action = nil
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(trigger.title, selection: kindBinding) {
                Text("未設定（この条件を削除）").tag(ActionKind?.none)
                Divider()
                ForEach(ActionKind.allCases, id: \.self) { k in
                    Text(k.title).tag(ActionKind?.some(k))
                }
            }
            if action?.kind == .shortcut {
                HStack {
                    Text("ショートカット").foregroundStyle(.secondary).fixedSize()
                    Spacer()
                    ShortcutRecorder(shortcut: Binding(get: { action?.shortcut }, set: { action?.shortcut = $0 }))
                }
                if trigger == .click && ((action?.shortcut != nil && canHold) || action?.holdWhilePressed == true) {
                    Picker("キーの押し方", selection: Binding(get: { action?.holdWhilePressed ?? false },
                                                       set: { action?.holdWhilePressed = $0 })) {
                        Text("1回押す").tag(false)
                        Text("ボタンを押している間、押し続ける").tag(true)
                    }
                    .pickerStyle(.radioGroup)
                }
            }
        }
    }
}

// MARK: - スクロール

private struct ScrollTab: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section {
                Text("ここの設定はマウスのホイールだけに効きます。トラックパッドのスクロールはそのままです。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("なめらかスクロール") {
                Toggle("なめらかにスクロールする", isOn: $state.config.scroll.smoothEnabled)
                LabeledContent("速さ") {
                    Slider(value: $state.config.scroll.speed, in: 0.3...3.0) {
                        EmptyView()
                    } minimumValueLabel: { Text("遅い") } maximumValueLabel: { Text("速い") }
                }
                .disabled(!state.config.scroll.smoothEnabled)
                LabeledContent("なめらかさ") {
                    Slider(value: $state.config.scroll.smoothness, in: 0...1) {
                        EmptyView()
                    } minimumValueLabel: { Text("きびきび") } maximumValueLabel: { Text("なめらか") }
                }
                .disabled(!state.config.scroll.smoothEnabled)
            }
            Section("スクロールの向き（マウスだけ）") {
                Toggle("上下の向きを逆にする", isOn: $state.config.scroll.reverseVertical)
                Toggle("左右の向きを逆にする", isOn: $state.config.scroll.reverseHorizontal)
            }
            Section("修飾キーを押しながらスクロール") {
                HStack {
                    Toggle("拡大・縮小", isOn: $state.config.scroll.zoomEnabled)
                    Spacer()
                    ModifierPicker(selection: $state.config.scroll.zoomModifier)
                        .disabled(!state.config.scroll.zoomEnabled)
                }
                HStack {
                    Toggle("横スクロール", isOn: $state.config.scroll.horizontalEnabled)
                    Spacer()
                    ModifierPicker(selection: $state.config.scroll.horizontalModifier)
                        .disabled(!state.config.scroll.horizontalEnabled)
                }
                if state.config.scroll.zoomEnabled && state.config.scroll.horizontalEnabled
                    && state.config.scroll.zoomModifier == state.config.scroll.horizontalModifier {
                    Text("同じキーを選んでいるときは「拡大・縮小」が優先されます。").font(.caption).foregroundStyle(.orange)
                }
                Text("拡大・縮小は、アプリの ⌘+ / ⌘- を送ります（Safari、Chrome、プレビューなど多くのアプリで使えます）。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ModifierPicker: View {
    @Binding var selection: ModifierSet

    var body: some View {
        Picker("", selection: $selection) {
            Text("⌘ コマンド").tag(ModifierSet.command)
            Text("⌥ オプション").tag(ModifierSet.option)
            Text("⌃ コントロール").tag(ModifierSet.control)
            Text("⇧ シフト").tag(ModifierSet.shift)
        }
        .labelsHidden()
        .frame(width: 160)
    }
}

// MARK: - 一般

private struct GeneralTab: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section {
                Toggle("このアプリの機能を使う", isOn: $state.config.enabled)
                if AppState.mode.mayRegisterLoginItem {
                    Toggle("Mac にログインしたときに自動で起動する", isOn: Binding(
                        get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                } else {
                    Text("\(AppState.mode.title)では、ログイン時の自動起動には登録しません。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if state.loginItemNeedsApproval {
                    Text("「システム設定 > 一般 > ログイン項目と機能拡張」で、このアプリをオンにしてください。")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section("許可") {
                if AppState.mode.needsAccessibility {
                    PermissionRow(title: "アクセシビリティ", granted: state.accessibilityGranted,
                                  purpose: "ボタンの元の動きを止めたり、キーを押したことにするために使います。",
                                  open: Permissions.openAccessibilitySettings)
                } else {
                    // 観察モードは読むだけなので、許可を求めず、設定を開くボタンも出さない
                    Text("アクセシビリティ：観察モードでは不要です").foregroundStyle(.secondary)
                }
                PermissionRow(title: "入力監視", granted: state.inputMonitoringGranted,
                              purpose: "サイドボタンなど、マウスのボタンの信号を受け取るために使います。",
                              open: Permissions.openInputMonitoringSettings)
                if state.inputMonitoringGranted && state.engineRunning && !AppState.isTestMode {
                    if state.hidRunning {
                        Label("マウスの信号を直接受信中（HID）", systemImage: "checkmark.circle")
                    } else {
                        Label("HIDを開始できません。予備経路で動作しながら2秒ごとに再試行します。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            if let app = state.conflictingApp {
                Section {
                    Label("「\(app)」が動いています。同じボタンに両方のアプリが反応すると、動作が二重になります。どちらか一方だけを使ってください。",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            Section("判定の細かい設定") {
                LabeledContent("長押しと判定するまで") {
                    HStack {
                        Slider(value: $state.config.longPressDuration, in: 0.25...1.5)
                        Text(String(format: "%.2f 秒", state.config.longPressDuration)).monospacedDigit().frame(width: 70)
                    }
                }
                LabeledContent("ジェスチャーと判定する距離") {
                    HStack {
                        Slider(value: $state.config.gestureThreshold, in: 15...150)
                        Text("\(Int(state.config.gestureThreshold))").monospacedDigit().frame(width: 70)
                    }
                }
                LabeledContent("押し続けを自動で離すまで") {
                    HStack {
                        Slider(value: $state.config.maxHoldDuration, in: 5...300, step: 5)
                        Text("\(Int(state.config.maxHoldDuration)) 秒").monospacedDigit().frame(width: 70)
                    }
                }
                Text("「ボタンを押している間、押し続ける」で、キーが押しっぱなしになるのを防ぐ安全装置です。スリープ・画面ロック・マウスの接続が切れたときも自動で離します。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("ダブルクリックの間隔は、macOS の「ダブルクリックの間隔」の設定に合わせます。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("設定はこの Mac の中だけに保存されます。インターネットへの通信はしません。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionRow: View {
    let title: String
    let granted: Bool
    let purpose: String
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title)：\(granted ? "許可済み" : "未許可")").bold()
                Text(purpose).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !granted {
                Button("システム設定を開く", action: open)
            }
        }
    }
}
