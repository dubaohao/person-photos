import Foundation

/// 按当前语言从应用语言包读取文本。
enum AppLocalization {
    private static var storedLanguage: AppLanguage {
        let rawValue = UserDefaults.standard.string(forKey: "appLanguage")
        return AppLanguage(rawValue: rawValue ?? "") ?? .system
    }

    /// 使用当前保存的语言读取本地化文本。
    static func text(_ key: String) -> String {
        text(key, language: storedLanguage)
    }

    /// 使用指定语言读取本地化文本。
    static func text(_ key: String, language: AppLanguage) -> String {
        NSLocalizedString(key, tableName: nil, bundle: language.bundle, value: key, comment: "")
    }

    /// 使用当前语言格式化包含动态参数的文本。
    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: storedLanguage.locale, arguments: arguments)
    }
}
