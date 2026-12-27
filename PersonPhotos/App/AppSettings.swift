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

/// 定义侧边栏中的资源分类。
enum PhotoFilter: String, CaseIterable, Identifiable {
    case allMedia = "all"
    case photos
    case videos

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .allMedia: "filter.allMedia"
        case .photos: "filter.photos"
        case .videos: "filter.videos"
        }
    }

    var systemImage: String {
        switch self {
        case .allMedia: "square.grid.2x2"
        case .photos: "photo"
        case .videos: "video"
        }
    }
}

/// 通用筛选：按导入时间范围。
enum MediaDateRange: String, CaseIterable, Identifiable {
    case all
    case today
    case last7Days
    case last30Days
    case thisYear

    var id: String { rawValue }

    var localizationKey: String { "filter.date.\(rawValue)" }

    /// 判断导入时间是否落在所选范围内。
    func matches(_ date: Date, calendar: Calendar = .current) -> Bool {
        switch self {
        case .all:
            return true
        case .today:
            return calendar.isDateInToday(date)
        case .last7Days:
            guard let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: Date())) else {
                return true
            }
            return date >= start
        case .last30Days:
            guard let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: Date())) else {
                return true
            }
            return date >= start
        case .thisYear:
            return calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        }
    }
}

/// 通用筛选：收藏状态三态。
enum FavoriteFilter: String, CaseIterable, Identifiable {
    case all
    case favoritesOnly
    case excludeFavorites

    var id: String { rawValue }

    var localizationKey: String { "filter.favorite.\(rawValue)" }
}

/// 通用筛选：文件体积区间。
enum MediaSizeRange: String, CaseIterable, Identifiable {
    case all
    case small
    case medium
    case large

    var id: String { rawValue }

    var localizationKey: String { "filter.size.\(rawValue)" }

    /// 判断文件字节数是否落在所选区间内。
    func matches(_ byteCount: Int64) -> Bool {
        switch self {
        case .all:
            return true
        case .small:
            return byteCount < 1_000_000
        case .medium:
            return (1_000_000..<10_000_000).contains(byteCount)
        case .large:
            return byteCount >= 10_000_000
        }
    }
}

/// 时间依据：导入时间或文件自身的拍摄/创建时间。
enum MediaDateField: String, CaseIterable, Identifiable {
    case importedAt
    case capturedAt

    var id: String { rawValue }

    var localizationKey: String { "dateField.\(rawValue)" }
}

/// 排序依据。
enum MediaSortField: String, CaseIterable, Identifiable {
    case importedAt
    case fileName
    case fileSize

    var id: String { rawValue }

    var localizationKey: String { "sort.\(rawValue)" }
}

/// 排序方向。
enum MediaSortOrder: String, CaseIterable, Identifiable {
    case descending
    case ascending

    var id: String { rawValue }

    var localizationKey: String { "sort.\(rawValue)" }
}

/// 网格展示模式：平铺或按导入时间分组。
enum MediaGroupingMode: String, CaseIterable, Identifiable {
    case none
    case year
    case month
    case day

    var id: String { rawValue }

    var localizationKey: String { "grouping.\(rawValue)" }

    var systemImage: String {
        switch self {
        case .none: "square.grid.2x2"
        case .year: "calendar"
        case .month: "calendar.badge.clock"
        case .day: "calendar.badge.today"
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

    @Published var sidebarOrder: [PhotoFilter] {
        didSet { defaults.set(sidebarOrder.map(\.rawValue), forKey: "sidebarOrder") }
    }

    @Published var thumbnailSize: Double {
        didSet { defaults.set(thumbnailSize, forKey: "thumbnailSize") }
    }

    @Published var showPhotoDate: Bool {
        didSet { defaults.set(showPhotoDate, forKey: "showPhotoDate") }
    }

    @Published var dateField: MediaDateField {
        didSet { defaults.set(dateField.rawValue, forKey: "mediaDateField") }
    }

    @Published var dateRange: MediaDateRange {
        didSet { defaults.set(dateRange.rawValue, forKey: "filterDateRange") }
    }

    @Published var favoriteFilter: FavoriteFilter {
        didSet { defaults.set(favoriteFilter.rawValue, forKey: "filterFavorite") }
    }

    @Published var sizeRange: MediaSizeRange {
        didSet { defaults.set(sizeRange.rawValue, forKey: "filterSizeRange") }
    }

    @Published var sortField: MediaSortField {
        didSet { defaults.set(sortField.rawValue, forKey: "sortField") }
    }

    @Published var sortOrder: MediaSortOrder {
        didSet { defaults.set(sortOrder.rawValue, forKey: "sortOrder") }
    }

    @Published var groupingMode: MediaGroupingMode {
        didSet { defaults.set(groupingMode.rawValue, forKey: "groupingMode") }
    }

    /// 当前是否启用了任意筛选条件。
    var hasActiveFilters: Bool {
        dateRange != .all || favoriteFilter != .all || sizeRange != .all
    }

    private let defaults = UserDefaults.standard

    /// 从用户默认设置恢复语言、主题和照片网格选项。
    init() {
        language = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .system
        theme = AppTheme(rawValue: defaults.string(forKey: "appTheme") ?? "") ?? .system
        defaultView = PhotoFilter(rawValue: defaults.string(forKey: "defaultView") ?? "") ?? .allMedia
        let storedOrder = defaults.array(forKey: "sidebarOrder") as? [String] ?? []
        sidebarOrder = Self.mergedSidebarOrder(storedOrder.compactMap(PhotoFilter.init(rawValue:)))
        thumbnailSize = defaults.object(forKey: "thumbnailSize") as? Double ?? 170
        showPhotoDate = defaults.object(forKey: "showPhotoDate") as? Bool ?? true
        dateField = MediaDateField(rawValue: defaults.string(forKey: "mediaDateField") ?? "") ?? .capturedAt
        dateRange = MediaDateRange(rawValue: defaults.string(forKey: "filterDateRange") ?? "") ?? .all
        favoriteFilter = FavoriteFilter(rawValue: defaults.string(forKey: "filterFavorite") ?? "") ?? .all
        sizeRange = MediaSizeRange(rawValue: defaults.string(forKey: "filterSizeRange") ?? "") ?? .all
        sortField = MediaSortField(rawValue: defaults.string(forKey: "sortField") ?? "") ?? .importedAt
        sortOrder = MediaSortOrder(rawValue: defaults.string(forKey: "sortOrder") ?? "") ?? .descending
        groupingMode = MediaGroupingMode(rawValue: defaults.string(forKey: "groupingMode") ?? "") ?? .none
    }

    /// 清除全部筛选条件，保留排序方式。
    func resetFilters() {
        dateRange = .all
        favoriteFilter = .all
        sizeRange = .all
    }

    /// 按拖动结果更新侧边栏分类顺序。
    func moveSidebarFilter(from source: IndexSet, to destination: Int) {
        var order = sidebarOrder
        order.move(fromOffsets: source, toOffset: destination)
        sidebarOrder = Self.mergedSidebarOrder(order)
    }

    /// 合并已保存的顺序与全部分类，兼容旧设置和新增分类。
    private static func mergedSidebarOrder(_ stored: [PhotoFilter]) -> [PhotoFilter] {
        var result: [PhotoFilter] = []
        for filter in stored where !result.contains(filter) { result.append(filter) }
        for filter in PhotoFilter.allCases where !result.contains(filter) { result.append(filter) }
        return result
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
