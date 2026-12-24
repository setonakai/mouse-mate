import Foundation

/// 「アプリを再起動」で /bin/sh に渡す引数。今のモードの指定（--observe / --trial）を付けて開き直す。
public enum RelaunchCommand {
    /// openCommand と delay は単体テスト用（本物の open を呼ばずに、渡る引数を確かめるため）。
    public static func shellArguments(bundlePath: String, mode: RunMode,
                                      openCommand: String = "/usr/bin/open", delay: Int = 1) -> [String] {
        ["-c", "sleep \(delay); \(openCommand) -n \"$0\" --args \"$@\"", bundlePath] + mode.launchArguments
    }
}
