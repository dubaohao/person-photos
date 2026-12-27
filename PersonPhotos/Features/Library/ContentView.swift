import SwiftUI
import UniformTypeIdentifiers

/// 组合侧边栏、照片网格、搜索和照片管理工具栏。
struct ContentView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var transfer: LANTransferService
    @State private var selectedSection: SidebarSelection? = .filter(.all)
    @State private var selectedPhotos: Set<PhotoItem.ID> = []
    @State private var previewedPhoto: PhotoItem?
    @State private var searchText = ""
    @State private var isImporting = false
    @State private var isConfirmingDeletion = false
    @State private var isShowingSettings = false

    private var selectedFilter: PhotoFilter? {
        if case .filter(let filter) = selectedSection { return filter }
        return nil
    }

    private var selectedPhotoItems: [PhotoItem] {
        library.photos.filter { selectedPhotos.contains($0.id) }
    }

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
                    ForEach(PhotoFilter.allCases) { filter in
                        Label(settings.text(filter.localizationKey), systemImage: filter.systemImage)
                            .tag(SidebarSelection.filter(filter))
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
        } detail: {
            transferDetail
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
            if selectedSection != .lanTransfer, let progress = transfer.sendProgress {
                LANProgressBanner(progress: progress, isSending: true, cancelAction: transfer.cancelSend)
                    .environmentObject(settings)
                    .padding()
            } else if selectedSection != .lanTransfer, let progress = transfer.receiptProgress {
                LANProgressBanner(progress: progress, isSending: false, cancelAction: nil)
                    .environmentObject(settings)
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
        .environmentObject(LANTransferService(library: PhotoLibrary()))
}

/// 侧边栏可选项目：照片筛选或局域网传输面板。
private enum SidebarSelection: Hashable {
    case filter(PhotoFilter)
    case lanTransfer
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
