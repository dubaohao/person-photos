import SwiftUI
import UniformTypeIdentifiers

/// 组合侧边栏、照片网格、搜索和照片管理工具栏。
struct ContentView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @State private var selectedFilter: PhotoFilter? = .all
    @State private var selectedPhotos: Set<PhotoItem.ID> = []
    @State private var previewedPhoto: PhotoItem?
    @State private var searchText = ""
    @State private var isImporting = false
    @State private var isConfirmingDeletion = false
    @State private var isShowingSettings = false

    private var visiblePhotos: [PhotoItem] {
        let filter = selectedFilter ?? .all
        let filteredPhotos = filter == .favorites ? library.photos.filter(\.isFavorite) : library.photos

        guard !searchText.isEmpty else { return filteredPhotos }
        return filteredPhotos.filter {
            $0.originalFileName.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var navigationTitle: String {
        settings.text((selectedFilter ?? .all).localizationKey)
    }

    private var isShowingError: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil },
            set: { isPresented in
                if !isPresented { library.errorMessage = nil }
            }
        )
    }

    /// 构建应用主界面并连接导入、预览与删除流程。
    var body: some View {
        NavigationSplitView {
            List(selection: $selectedFilter) {
                Section {
                    ForEach(PhotoFilter.allCases) { filter in
                        Label(settings.text(filter.localizationKey), systemImage: filter.systemImage)
                            .tag(filter)
                    }
                } header: {
                    Text(settings.text("sidebar.albums"))
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        } detail: {
            PhotoGridView(
                photos: visiblePhotos,
                selectedPhotos: $selectedPhotos,
                previewedPhoto: $previewedPhoto,
                isFavoritesView: selectedFilter == .favorites,
                hasSearchText: !searchText.isEmpty
            )
            .navigationTitle(navigationTitle)
            .navigationSubtitleOnMacOS(settings.format("photos.count", visiblePhotos.count))
            .searchable(
                text: $searchText,
                placement: .toolbar,
                prompt: Text(settings.text("search.prompt"))
            )
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if selectedPhotos.count == 1 {
                        Button(action: previewSelectedPhoto) {
                            Label(settings.text("action.quickLook"), systemImage: "eye")
                        }
                        .helpOnMacOS(settings.text("action.quickLookSelected"))
                    }

                    if !selectedPhotos.isEmpty {
                        Button(role: .destructive) {
                            isConfirmingDeletion = true
                        } label: {
                            Label(settings.text("action.delete"), systemImage: "trash")
                        }
                        .helpOnMacOS(settings.text("action.deleteSelected"))
                    }

                    Button {
                        isImporting = true
                    } label: {
                        Label(settings.text("action.import"), systemImage: "plus")
                    }
                    .helpOnMacOS(settings.text("action.importHelp"))

                    #if os(iOS)
                    Button {
                        isShowingSettings = true
                    } label: {
                        Label(settings.text("settings.title"), systemImage: "gearshape")
                    }
                    #endif
                }
            }
        }
        .minFrameForDesktop(minWidth: 760, minHeight: 480)
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true,
            onCompletion: importPhotos
        )
        .sheet(isPresented: $isShowingSettings) {
            SettingsSheet()
                .environmentObject(library)
                .environmentObject(settings)
        }
        .sheet(item: $previewedPhoto) { photo in
            PhotoDetailView(photo: photo)
                .environmentObject(library)
                .environmentObject(settings)
        }
        .alert(settings.text("delete.title"), isPresented: $isConfirmingDeletion) {
            Button(settings.text("action.cancel"), role: .cancel) {}
            Button(settings.text("action.delete"), role: .destructive, action: deleteSelectedPhotos)
        } message: {
            Text(settings.format("delete.message", selectedPhotos.count))
        }
        .alert(settings.text("error.title"), isPresented: isShowingError) {
            Button(settings.text("action.ok")) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? settings.text("error.retry"))
        }
        .onAppear {
            selectedFilter = settings.defaultView
        }
        .onChange(of: selectedFilter) { _, _ in
            selectedPhotos.removeAll()
        }
    }

    /// 处理系统文件选择器返回的图片地址或错误。
    private func importPhotos(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            library.importPhotos(from: urls)
        case .failure(let error):
            library.errorMessage = settings.format("error.openPicker", error.localizedDescription)
        }
    }

    /// 在用户确认后删除当前选中的照片并清空选择状态。
    private func deleteSelectedPhotos() {
        library.deletePhotos(withIDs: selectedPhotos)
        selectedPhotos.removeAll()
        previewedPhoto = nil
    }

    /// 打开当前唯一选中照片的大图预览。
    private func previewSelectedPhoto() {
        guard selectedPhotos.count == 1,
              let selectedID = selectedPhotos.first,
              let photo = library.photos.first(where: { $0.id == selectedID }) else { return }
        previewedPhoto = photo
    }
}

#Preview {
    ContentView()
        .environmentObject(PhotoLibrary())
        .environmentObject(AppSettings())
}

/// iOS 上以 sheet 呈现设置页；macOS 使用系统原生的设置窗口。
private struct SettingsSheet: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsView()
                .navigationTitle(settings.text("settings.title"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(settings.text("action.ok")) { dismiss() }
                    }
                }
        }
        .environmentObject(library)
        .environmentObject(settings)
    }
}
