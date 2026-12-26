import SwiftUI

/// 个人相簿原生 macOS 应用入口。
@main
struct PersonPhotosApp: App {
    @StateObject private var library = PhotoLibrary()
    @StateObject private var settings = AppSettings()

    /// 配置主窗口、原生设置窗口及共享应用状态。
    var body: some Scene {
        WindowGroup(settings.text("app.name")) {
            ContentView()
                .environmentObject(library)
                .environmentObject(settings)
                .environment(\.locale, settings.language.locale)
                .preferredColorScheme(settings.theme.colorScheme)
        }
        .defaultSize(width: 1_100, height: 720)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environmentObject(library)
                .environmentObject(settings)
                .environment(\.locale, settings.language.locale)
                .preferredColorScheme(settings.theme.colorScheme)
        }
    }
}
