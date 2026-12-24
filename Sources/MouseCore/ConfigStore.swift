import Foundation

/// v1 は旧アプリ専用。更新後も元のバイト列を残し、新条件を混ぜない。
public enum ConfigStore {
    public static let current = "config.v2"
    public static let legacy = "config.v1"

    public static func read(_ data: (String) -> Data?) -> AppConfig? {
        for key in [current, legacy] {
            if let bytes = data(key), let config = try? JSONDecoder().decode(AppConfig.self, from: bytes) {
                return config
            }
        }
        return nil
    }

    public static func save(_ config: AppConfig, write: (Data, String) -> Void) throws {
        write(try JSONEncoder().encode(config), current)
    }
}
