import SwiftUI

/// 定义应用支持的界面语言。
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case simplifiedChinese
    case english

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .system: "language.system"
        case .simplifiedChinese: "language.zhHans"
        case .english: "language.english"
        }
    }

    var locale: Locale {
        switch self {
        case .system: .current
        case .simplifiedChinese: Locale(identifier: "zh-Hans")
        case .english: Locale(identifier: "en")
        }
    }

    var bundle: Bundle {
        let resourceName: String?
        switch self {
        case .system: resourceName = nil
        case .simplifiedChinese: resourceName = "zh-Hans"
        case .english: resourceName = "en"
        }

        guard let resourceName,
              let path = Bundle.main.path(forResource: resourceName, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return .main
        }
        return bundle
    }
}

/// 定义应用的外观颜色方案。
enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .system: "theme.system"
        case .light: "theme.light"
        case .dark: "theme.dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// 定义侧边栏中可切换的照片筛选范围。
enum PhotoFilter: String, CaseIterable, Identifiable {
    case all
    case favorites

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .all: "filter.all"
        case .favorites: "filter.favorites"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "photo.on.rectangle.angled"
        case .favorites: "heart"
        }
    }
}

/// 保存并发布应用设置，使所有窗口即时响应变化。
@MainActor
final class AppSettings: ObservableObject {
    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: "appLanguage") }
    }

    @Published var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: "appTheme") }
    }

    @Published var defaultView: PhotoFilter {
        didSet { defaults.set(defaultView.rawValue, forKey: "defaultView") }
    }

    @Published var thumbnailSize: Double {
        didSet { defaults.set(thumbnailSize, forKey: "thumbnailSize") }
    }

    @Published var showPhotoDate: Bool {
        didSet { defaults.set(showPhotoDate, forKey: "showPhotoDate") }
    }

    private let defaults = UserDefaults.standard

    /// 从用户默认设置恢复语言、主题和照片网格选项。
    init() {
        language = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .system
        theme = AppTheme(rawValue: defaults.string(forKey: "appTheme") ?? "") ?? .system
        defaultView = PhotoFilter(rawValue: defaults.string(forKey: "defaultView") ?? "") ?? .all
        thumbnailSize = defaults.object(forKey: "thumbnailSize") as? Double ?? 170
        showPhotoDate = defaults.object(forKey: "showPhotoDate") as? Bool ?? true
    }

    /// 返回当前界面语言对应的文本。
    func text(_ key: String) -> String {
        AppLocalization.text(key, language: language)
    }

    /// 使用当前界面语言和动态参数生成本地化文本。
    func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: language.locale, arguments: arguments)
    }
}
