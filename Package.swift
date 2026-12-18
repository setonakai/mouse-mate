// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MouseVoiceButton",
    platforms: [.macOS(.v13)],
    targets: [
        // 画面や OS に依存しない部分（設定の形、ボタンの判定、スクロールの計算）。テストしやすくするため分けている。
        .target(name: "MouseCore"),
        // メニューバーアプリ本体。
        .executableTarget(name: "MouseVoiceButton", dependencies: ["MouseCore"]),
        .testTarget(name: "MouseCoreTests", dependencies: ["MouseCore"]),
    ]
)
