import SwiftUI

/// 提供语言、外观、网格、照片库和局域网传输设置。
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var transfer: LANTransferService

    /// macOS 使用标签式设置窗口；iOS 合并为单页分组表单，避免标签嵌套。
    var body: some View {
        #if os(macOS)
        TabView {
            Form { generalSections }
                .formStyle(.grouped)
                .padding()
                .tabItem {
                    Label(settings.text("settings.general"), systemImage: "gearshape")
                }

            Form { librarySections }
                .formStyle(.grouped)
                .padding()
                .tabItem {
                    Label(settings.text("settings.library"), systemImage: "photo.on.rectangle.angled")
                }

            Form { lanSections }
                .formStyle(.grouped)
                .padding()
                .tabItem {
                    Label(settings.text("transfer.title"), systemImage: "dot.radiowaves.left.and.right")
                }
        }
        .frame(width: 540, height: 400)
        .navigationTitle(settings.text("settings.title"))
        #else
        Form {
            generalSections
            librarySections
            lanSections
        }
        .formStyle(.grouped)
        .navigationTitle(settings.text("settings.title"))
        #endif
    }

    /// 语言、主题和照片展示选项。
    @ViewBuilder
    private var generalSections: some View {
        Section {
            Picker(settings.text("settings.language"), selection: $settings.language) {
                ForEach(AppLanguage.allCases) { language in
                    Text(settings.text(language.localizationKey)).tag(language)
                }
            }

            Picker(settings.text("settings.theme"), selection: $settings.theme) {
                ForEach(AppTheme.allCases) { theme in
                    Text(settings.text(theme.localizationKey)).tag(theme)
                }
            }
        }

        Section {
            Picker(settings.text("settings.defaultView"), selection: $settings.defaultView) {
                ForEach(PhotoFilter.allCases) { filter in
                    Text(settings.text(filter.localizationKey)).tag(filter)
                }
            }

            LabeledContent {
                HStack(spacing: 12) {
                    Slider(value: $settings.thumbnailSize, in: 140...260, step: 20)
                        .frame(width: 190)
                    Text("\(Int(settings.thumbnailSize)) pt")
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
            } label: {
                Text(settings.text("settings.thumbnailSize"))
            }

            Picker(settings.text("dateField.title"), selection: $settings.dateField) {
                ForEach(MediaDateField.allCases) { field in
                    Text(settings.text(field.localizationKey)).tag(field)
                }
            }

            Toggle(settings.text("settings.showDates"), isOn: $settings.showPhotoDate)
        }
    }

    /// 照片库位置、照片数量和访达入口。
    @ViewBuilder
    private var librarySections: some View {
        Section {
            LabeledContent {
                Text("\(library.photos.count)")
                    .monospacedDigit()
            } label: {
                Text(settings.text("settings.photoCount"))
            }

            #if os(macOS)
            LabeledContent {
                VStack(alignment: .trailing, spacing: 10) {
                    Text(library.location.path)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.trailing)
                    Button(settings.text("settings.showInFinder"), action: showLibraryInFinder)
                }
            } label: {
                Text(settings.text("settings.libraryLocation"))
            }
            #else
            LabeledContent {
                VStack(alignment: .trailing, spacing: 10) {
                    Text(library.location.path)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.trailing)
                    Button(settings.text("settings.copyPath"), action: showLibraryInFinder)
                }
            } label: {
                Text(settings.text("settings.libraryLocation"))
            }
            #endif
        } header: {
            Text(settings.text("settings.library"))
        }
    }

    /// 局域网传输开关和设备名称说明。
    @ViewBuilder
    private var lanSections: some View {
        Section {
            Toggle(settings.text("transfer.enable"), isOn: $transfer.isEnabled)
            LabeledContent {
                Text(transfer.deviceInfo.name)
                    .textSelection(.enabled)
            } label: {
                Text(settings.text("transfer.deviceName"))
            }
        } header: {
            Text(settings.text("transfer.title"))
        } footer: {
            Text(settings.text("transfer.description"))
        }
    }

    /// 在访达中打开应用专属的照片库目录。
    private func showLibraryInFinder() {
        revealLibraryDirectory(library.location)
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppSettings())
        .environmentObject(PhotoLibrary())
        .environmentObject(LANTransferService(library: PhotoLibrary()))
}
