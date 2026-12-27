import SwiftUI
import UniformTypeIdentifiers

/// 组合侧边栏、照片网格、搜索和照片管理工具栏。
struct ContentView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var transfer: LANTransferService
    @State private var selectedSection: SidebarSelection? = .filter(.allMedia)
    @State private var selectedPhotos: Set<PhotoItem.ID> = []
    @State private var previewedPhoto: PhotoItem?
    @State private var searchText = ""
    @State private var isImporting = false
    @State private var isConfirmingDeletion = false
    @State private var isShowingSettings = false
    @State private var isSelectionMode = false

    private var selectedFilter: PhotoFilter? {
        if case .filter(let filter) = selectedSection { return filter }
        return nil
    }

    private var selectedPhotoItems: [PhotoItem] {
        library.photos.filter { selectedPhotos.contains($0.id) }
    }

    private var visiblePhotos: [PhotoItem] {
        let filter = selectedFilter ?? .allMedia
        let filtered = library.photos.filter { photo in
            switch filter {
            case .allMedia: break
            case .photos: if photo.isVideo { return false }
            case .videos: if !photo.isVideo { return false }
            }

            if !searchText.isEmpty,
               !photo.originalFileName.localizedCaseInsensitiveContains(searchText) {
                return false
            }
            if !settings.dateRange.matches(photo.importedAt) { return false }
            switch settings.favoriteFilter {
            case .all: break
            case .favoritesOnly: if !photo.isFavorite { return false }
            case .excludeFavorites: if photo.isFavorite { return false }
            }
            if !settings.sizeRange.matches(library.fileSize(for: photo)) { return false }
            return true
        }

        let ascending = settings.sortOrder == .ascending
        return filtered.sorted { lhs, rhs in
            switch settings.sortField {
            case .importedAt:
                if lhs.importedAt != rhs.importedAt {
                    return ascending ? lhs.importedAt < rhs.importedAt : lhs.importedAt > rhs.importedAt
                }
            case .fileName:
                let result = lhs.originalFileName.localizedCaseInsensitiveCompare(rhs.originalFileName)
                if result != .orderedSame {
                    return ascending ? result == .orderedAscending : result == .orderedDescending
                }
            case .fileSize:
                let leftSize = library.fileSize(for: lhs)
                let rightSize = library.fileSize(for: rhs)
                if leftSize != rightSize {
                    return ascending ? leftSize < rightSize : leftSize > rightSize
                }
            }
            return lhs.originalFileName.localizedCaseInsensitiveCompare(rhs.originalFileName) == .orderedAscending
        }
    }

    private var navigationTitle: String {
        settings.text((selectedFilter ?? .allMedia).localizationKey)
    }

    private var isShowingError: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil || transfer.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    library.errorMessage = nil
                    transfer.errorMessage = nil
                }
            }
        )
    }

    private var activeError: String? {
        library.errorMessage ?? transfer.errorMessage
    }

    private var isShowingStatus: Binding<Bool> {
        Binding(
            get: { transfer.statusMessage != nil },
            set: { isPresented in
                if !isPresented { transfer.statusMessage = nil }
            }
        )
    }

    private var isShowingIncomingTransfer: Binding<Bool> {
        Binding(
            get: { transfer.incomingTransfer != nil },
            set: { isPresented in
                if !isPresented { transfer.rejectIncoming() }
            }
        )
    }

    /// 构建应用主界面并连接导入、预览与删除流程。
    var body: some View {
        NavigationSplitView {
            List(selection: $selectedSection) {
                Section {
                    ForEach(settings.sidebarOrder) { filter in
                        Label(settings.text(filter.localizationKey), systemImage: filter.systemImage)
                            .tag(SidebarSelection.filter(filter))
                    }
                    .onMove { source, destination in
                        settings.moveSidebarFilter(from: source, to: destination)
                    }
                } header: {
                    Text(settings.text("sidebar.albums"))
                }

                Section {
                    Label(settings.text("transfer.title"), systemImage: "dot.radiowaves.left.and.right")
                        .tag(SidebarSelection.lanTransfer)
                } header: {
                    Text(settings.text("sidebar.tools"))
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
            #endif
        } detail: {
            transferDetail
        }
        .minFrameForDesktop(minWidth: 760, minHeight: 480)
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.image, .movie],
            allowsMultipleSelection: true,
            onCompletion: importPhotos
        )
        .sheet(isPresented: $isShowingSettings) {
            SettingsSheet()
                .environmentObject(library)
                .environmentObject(settings)
                .environmentObject(transfer)
        }
        .sheet(isPresented: isShowingIncomingTransfer) {
            LANIncomingTransferSheet()
                .environmentObject(transfer)
                .environmentObject(settings)
        }
        .sheet(item: $previewedPhoto) { photo in
            PhotoDetailView(photo: photo)
                .environmentObject(library)
                .environmentObject(settings)
        }
        .overlay(alignment: .bottom) {
            if selectedSection != .lanTransfer {
                VStack(spacing: 10) {
                    if let progress = transfer.sendProgress {
                        LANProgressBanner(progress: progress, isSending: true, cancelAction: transfer.cancelSend)
                            .environmentObject(settings)
                    } else if let progress = transfer.receiptProgress {
                        LANProgressBanner(progress: progress, isSending: false, cancelAction: nil)
                            .environmentObject(settings)
                    }

                    if !selectedPhotos.isEmpty {
                        SelectionFloatingBar(count: selectedPhotos.count, clearAction: clearSelection)
                            .environmentObject(settings)
                    }
                }
                .padding()
            }
        }
        .alert(settings.text("delete.title"), isPresented: $isConfirmingDeletion) {
            Button(settings.text("action.cancel"), role: .cancel) {}
            Button(settings.text("action.delete"), role: .destructive, action: deleteSelectedPhotos)
        } message: {
            Text(settings.format("delete.message", selectedPhotos.count))
        }
        .alert(settings.text("error.title"), isPresented: isShowingError) {
            Button(settings.text("action.ok")) {
                library.errorMessage = nil
                transfer.errorMessage = nil
            }
        } message: {
            Text(activeError ?? settings.text("error.retry"))
        }
        .alert(settings.text("transfer.title"), isPresented: isShowingStatus) {
            Button(settings.text("action.ok")) { transfer.statusMessage = nil }
        } message: {
            Text(transfer.statusMessage ?? "")
        }
        .onAppear {
            selectedSection = .filter(settings.defaultView)
        }
        .onChange(of: selectedSection) { oldValue, newValue in
            if case .filter = oldValue, case .filter = newValue {
                selectedPhotos.removeAll()
            }
            if case .lanTransfer = newValue { isSelectionMode = false }
        }
        .onChange(of: visiblePhotos.map(\.id)) { _, _ in
            let visibleIDs = Set(visiblePhotos.map(\.id))
            let pruned = selectedPhotos.intersection(visibleIDs)
            if pruned != selectedPhotos { selectedPhotos = pruned }
        }
    }

    /// 根据侧边栏选择展示照片网格或局域网传输面板。
    @ViewBuilder
    private var transferDetail: some View {
        if selectedSection == .lanTransfer {
            LANTransferView()
                .environmentObject(transfer)
                .environmentObject(settings)
                .navigationTitle(settings.text("transfer.title"))
        } else {
            photoGridDetail
        }
    }

    private var photoGridDetail: some View {
        PhotoGridView(
            photos: visiblePhotos,
            selectedPhotos: $selectedPhotos,
            previewedPhoto: $previewedPhoto,
            isSelectionMode: $isSelectionMode,
            hasActiveFilters: settings.hasActiveFilters,
            isVideosView: selectedFilter == .videos,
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
                    Menu {
                        filterMenuContent
                    } label: {
                        Label(
                            settings.text("action.filter"),
                            systemImage: settings.hasActiveFilters
                                ? "line.3.horizontal.decrease.circle.fill"
                                : "line.3.horizontal.decrease.circle"
                        )
                    }
                    .helpOnMacOS(settings.text("action.filter"))

                    Menu {
                        sortMenuContent
                    } label: {
                        Label(settings.text("action.sort"), systemImage: "arrow.up.arrow.down")
                    }
                    .helpOnMacOS(settings.text("action.sort"))

                    if !visiblePhotos.isEmpty {
                        Menu {
                            Button(settings.text("action.selectAll")) { selectAllVisible() }
                            Button(settings.text("action.clearSelection"), action: clearSelection)
                                .disabled(selectedPhotos.isEmpty)
                            Button(settings.text("action.invertSelection")) { invertSelection() }
                        } label: {
                            Label(settings.text("action.selection"), systemImage: "checkmark.rectangle.stack")
                        }
                        .helpOnMacOS(settings.text("action.selection"))
                    }

                    if selectedPhotos.count == 1 && !isSelectionMode {
                        Button(action: previewSelectedPhoto) {
                            Label(settings.text("action.quickLook"), systemImage: "eye")
                        }
                        .helpOnMacOS(settings.text("action.quickLookSelected"))
                    }

                    if !selectedPhotos.isEmpty {
                        Menu {
                            if transfer.peers.isEmpty {
                                Text(settings.text("transfer.noPeers"))
                                Button(settings.text("action.refresh")) { transfer.refreshPeers() }
                            } else {
                                ForEach(transfer.peers) { peer in
                                    Button {
                                        transfer.send(photos: selectedPhotoItems, to: peer)
                                    } label: {
                                        Label(peer.name, systemImage: "laptopcomputer.and.iphone")
                                    }
                                }
                            }
                        } label: {
                            Label(settings.text("transfer.send"), systemImage: "square.and.arrow.up")
                        }
                        .helpOnMacOS(settings.text("action.sendHelp"))
                    }

                    if !selectedPhotos.isEmpty {
                        Button(role: .destructive) {
                            isConfirmingDeletion = true
                        } label: {
                            Label(settings.text("action.delete"), systemImage: "trash")
                        }
                        .helpOnMacOS(settings.text("action.deleteSelected"))
                    }

                    if isSelectionMode {
                        Button {
                            isSelectionMode = false
                            selectedPhotos.removeAll()
                        } label: {
                            Label(settings.text("action.done"), systemImage: "checkmark")
                        }
                    }

                    if !isSelectionMode {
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
    }

    /// 通用筛选菜单：时间范围、收藏状态与文件大小区间。
    @ViewBuilder
    private var filterMenuContent: some View {
        Picker(settings.text("filter.date.title"), selection: $settings.dateRange) {
            ForEach(MediaDateRange.allCases) { range in
                Text(settings.text(range.localizationKey)).tag(range)
            }
        }
        Picker(settings.text("filter.favorite.title"), selection: $settings.favoriteFilter) {
            ForEach(FavoriteFilter.allCases) { filter in
                Text(settings.text(filter.localizationKey)).tag(filter)
            }
        }
        Picker(settings.text("filter.size.title"), selection: $settings.sizeRange) {
            ForEach(MediaSizeRange.allCases) { range in
                Text(settings.text(range.localizationKey)).tag(range)
            }
        }
        Divider()
        Button(settings.text("action.resetFilters")) { settings.resetFilters() }
            .disabled(!settings.hasActiveFilters)
    }

    /// 排序菜单：排序依据与升降序，设置会自动持久化。
    @ViewBuilder
    private var sortMenuContent: some View {
        Picker(settings.text("sort.title"), selection: $settings.sortField) {
            ForEach(MediaSortField.allCases) { field in
                Text(settings.text(field.localizationKey)).tag(field)
            }
        }
        Picker(settings.text("sort.order"), selection: $settings.sortOrder) {
            ForEach(MediaSortOrder.allCases) { order in
                Text(settings.text(order.localizationKey)).tag(order)
            }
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

    /// 全选当前筛选后的可见项目。
    private func selectAllVisible() {
        selectedPhotos = Set(visiblePhotos.map(\.id))
    }

    /// 基于当前筛选后的可见集合反选。
    private func invertSelection() {
        selectedPhotos = Set(visiblePhotos.map(\.id)).subtracting(selectedPhotos)
    }

    /// 取消全部选中并退出 iOS 多选状态。
    private func clearSelection() {
        selectedPhotos.removeAll()
        isSelectionMode = false
    }

    /// 在用户确认后删除当前选中的照片并清空选择状态。
    private func deleteSelectedPhotos() {
        library.deletePhotos(withIDs: selectedPhotos)
        selectedPhotos.removeAll()
        isSelectionMode = false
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
        .environmentObject(LANTransferService(library: PhotoLibrary()))
}

/// 侧边栏可选项目：照片筛选或局域网传输面板。
private enum SidebarSelection: Hashable {
    case filter(PhotoFilter)
    case lanTransfer
}

/// 选中项目后在底部悬浮显示数量，并提供一键取消选中。
private struct SelectionFloatingBar: View {
    let count: Int
    let clearAction: () -> Void

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)

            Text(settings.format("selection.count", count))
                .font(.headline)
                .monospacedDigit()

            Divider()
                .frame(height: 18)

            Button(action: clearAction) {
                Label(settings.text("action.clearSelection"), systemImage: "xmark")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .fixedSize()
    }
}

/// iOS 上以 sheet 呈现设置页；macOS 使用系统原生的设置窗口。
private struct SettingsSheet: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var transfer: LANTransferService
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
        .environmentObject(transfer)
    }
}
