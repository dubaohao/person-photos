import SwiftUI

/// 个人相簿原生应用入口（macOS / iOS 共用）。
@main
struct PersonPhotosApp: App {
    @StateObject private var library: PhotoLibrary
    @StateObject private var settings = AppSettings()
    @StateObject private var transfer: LANTransferService

    init() {
        let photoLibrary = PhotoLibrary()
        _library = StateObject(wrappedValue: photoLibrary)
        _transfer = StateObject(wrappedValue: LANTransferService(library: photoLibrary))
    }

    /// 配置主窗口、原生设置窗口及共享应用状态。
    var body: some Scene {
#if os(macOS)
        WindowGroup(settings.text("app.name")) { mainContent }
            .defaultSize(width: 1_100, height: 720)
            .windowResizability(.contentMinSize)

        Settings { settingsContent }
#else
        WindowGroup(settings.text("app.name")) { mainContent }
#endif
    }

    /// 主界面，注入照片库与偏好设置。
    private var mainContent: some View {
        ContentView()
            .environmentObject(library)
            .environmentObject(settings)
            .environmentObject(transfer)
            .environment(\.locale, settings.language.locale)
            .preferredColorScheme(settings.theme.colorScheme)
            .task { transfer.start() }
    }

    /// 设置界面；macOS 走独立的设置窗口，iOS 由主界面以 sheet 呈现。
    private var settingsContent: some View {
        SettingsView()
            .environmentObject(library)
            .environmentObject(settings)
            .environmentObject(transfer)
            .environment(\.locale, settings.language.locale)
            .preferredColorScheme(settings.theme.colorScheme)
    }
}
