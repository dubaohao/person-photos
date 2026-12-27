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
#if os(iOS)
    @State private var isShowingImportOptions = false
    @State private var isShowingPhotosPicker = false
#endif
    @State private var isSelectionMode = false
    @State private var isShowingErrorAlert = false
    @State private var isShowingStatusAlert = false
    @State private var isConfirmingDeletion = false
    @State private var isShowingPresentation = false
#if os(iOS)
    @State private var iosTab: IOSTab = .library
#endif
    @State private var isCreatingAlbum = false
    @State private var newAlbumName = ""
    @State private var targetFolderForNewAlbum: AlbumFolder.ID?
    @State private var albumToRename: Album?
    @State private var isRenamingAlbum = false
    @State private var renameAlbumName = ""
    @State private var albumToDelete: Album?
    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @State private var folderToRename: AlbumFolder?
    @State private var isRenamingFolder = false
    @State private var renameFolderName = ""
    @State private var folderToDelete: AlbumFolder?
    @State private var isConfirmingFolderDeletion = false
    @State private var collapsedFolderIDs: Set<AlbumFolder.ID> = []
#if os(macOS)
    @State private var isDropTargeted = false
    @State private var isShowingPhotosLibraryPicker = false
    @State private var highlightedAlbumID: Album.ID?
    @State private var highlightedFolderID: AlbumFolder.ID?
    @State private var isUngroupedDropTargeted = false
#endif

    private var selectedFilter: PhotoFilter? {
        if case .filter(let filter) = selectedSection { return filter }
        return nil
    }

    private var selectedFolderID: AlbumFolder.ID? {
        if case .folder(let id) = selectedSection { return id }
        return nil
    }

    private var selectedAlbumID: Album.ID? {
        if case .album(let id) = selectedSection { return id }
        return nil
    }

    private var selectedPhotoItems: [PhotoItem] {
        library.photos.filter { selectedPhotos.contains($0.id) }
    }

    private var albumsAvailableToAdd: [Album] {
        guard !selectedPhotos.isEmpty else { return [] }
        return library.albums.filter { !selectedPhotos.isSubset(of: $0.photoIDs) }
    }

    private var albumsAvailableToRemove: [Album] {
        guard !selectedPhotos.isEmpty else { return [] }
        return library.albums.filter { !selectedPhotos.isDisjoint(with: $0.photoIDs) }
    }

    private var visiblePhotos: [PhotoItem] {
        let candidates: [PhotoItem]
        switch selectedSection {
        case .filter(.allMedia), .none:
            candidates = library.photos
        case .filter(.photos):
            candidates = library.photos.filter { !$0.isVideo }
        case .filter(.videos):
            candidates = library.photos.filter(\.isVideo)
        case .uncategorized:
            let ids = library.uncategorizedPhotoIDs
            candidates = library.photos.filter { ids.contains($0.id) }
        case .folder(let id):
            let ids = folderPhotoIDs(id)
            candidates = library.photos.filter { ids.contains($0.id) }
        case .album(let id):
            let ids = library.albums.first(where: { $0.id == id })?.photoIDs ?? []
            candidates = library.photos.filter { ids.contains($0.id) }
        case .lanTransfer:
            candidates = []
        }

        let filtered = candidates.filter { photo in
            if !searchText.isEmpty,
               !photo.originalFileName.localizedCaseInsensitiveContains(searchText) {
                return false
            }
            if !settings.dateRange.matches(photo.effectiveDate(for: settings.dateField)) { return false }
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
                let leftDate = lhs.effectiveDate(for: settings.dateField)
                let rightDate = rhs.effectiveDate(for: settings.dateField)
                if leftDate != rightDate {
                    return ascending ? leftDate < rightDate : leftDate > rightDate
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
        switch selectedSection {
        case .filter(let filter):
            return settings.text(filter.localizationKey)
        case .uncategorized:
            return settings.text("album.uncategorized")
        case .folder(let id):
            return library.folders.first(where: { $0.id == id })?.name ?? settings.text("folder.title")
        case .album(let id):
            return library.albums.first(where: { $0.id == id })?.name ?? settings.text("sidebar.myAlbums")
        case .lanTransfer:
            return settings.text("transfer.title")
        case .none:
            return settings.text("filter.allMedia")
        }
    }

    private var emptyStateKind: PhotoGridEmptyState {
        if selectedSection == .uncategorized { return .uncategorized }
        if selectedFolderID != nil { return .folder }
        if selectedAlbumID != nil { return .album }
        if selectedFilter == .videos { return .videos }
        return .library
    }

    private func folderPhotoIDs(_ folderID: AlbumFolder.ID) -> Set<PhotoItem.ID> {
        let albumIDs = library.folders.first(where: { $0.id == folderID })?.albumIDs ?? []
        return library.albums.filter { albumIDs.contains($0.id) }
            .reduce(into: Set<PhotoItem.ID>()) { $0.formUnion($1.photoIDs) }
    }

    private func sidebarCount(for selection: SidebarSelection) -> Int {
        switch selection {
        case .filter(.allMedia): library.photos.count
        case .filter(.photos): library.photos.filter { !$0.isVideo }.count
        case .filter(.videos): library.photos.filter(\.isVideo).count
        case .uncategorized: library.uncategorizedPhotoIDs.count
        case .folder(let id): folderPhotoIDs(id).count
        case .album(let id): library.albums.first(where: { $0.id == id })?.photoIDs.count ?? 0
        case .lanTransfer: 0
        }
    }

    private func moveAlbum(dragged payload: String, over target: Album) -> Bool {
        guard payload.hasPrefix("album:"),
              let sourceID = UUID(uuidString: String(payload.dropFirst("album:".count))),
              sourceID != target.id else { return false }
        let sourceFolder = library.folder(containing: sourceID)?.id
        let targetFolder = library.folder(containing: target.id)?.id
        if sourceFolder != targetFolder {
            library.moveAlbum(sourceID, toFolder: targetFolder)
        } else {
            library.reorderAlbum(sourceID, relativeTo: target.id)
        }
        return true
    }

    private func handleFolderDrop(_ payload: String, on folder: AlbumFolder) -> Bool {
        guard payload.hasPrefix("album:"),
              let albumID = UUID(uuidString: String(payload.dropFirst("album:".count))),
              library.albums.contains(where: { $0.id == albumID }) else { return false }
        library.moveAlbum(albumID, toFolder: folder.id)
        return true
    }

    private func moveAlbumToUngrouped(_ payload: String) -> Bool {
        guard payload.hasPrefix("album:"),
              let albumID = UUID(uuidString: String(payload.dropFirst("album:".count))),
              library.albums.contains(where: { $0.id == albumID }) else { return false }
        library.moveAlbum(albumID, toFolder: nil)
        return true
    }

    #if os(macOS)
    private func sidebarAlbumRow(_ album: Album) -> some View {
        Label(album.name, systemImage: "folder")
            .badge(album.photoIDs.count)
            .contentShape(Rectangle())
            .contextMenu {
                Button(settings.text("album.rename")) { startRenameAlbum(album) }
                Button(settings.text("album.delete"), role: .destructive) {
                    albumToDelete = album
                }
                if library.folder(containing: album.id) != nil {
                    Button(settings.text("folder.ungrouped")) {
                        library.moveAlbum(album.id, toFolder: nil)
                    }
                } else if !library.folders.isEmpty {
                    Menu(settings.text("folder.moveTo")) {
                        ForEach(library.folders) { folder in
                            Button(folder.name) { library.moveAlbum(album.id, toFolder: folder.id) }
                        }
                    }
                }
            }
            .draggable("album:\(album.id.uuidString)")
            .dropDestination(for: String.self) { items, _ in
                guard let item = items.first else { return false }
                return moveAlbum(dragged: item, over: album)
            } isTargeted: { targeted in
                highlightedAlbumID = targeted ? album.id : nil
            }
            .listRowBackground(
                highlightedAlbumID == album.id
                    ? Color.accentColor.opacity(0.14)
                    : Color.clear
            )
            .tag(SidebarSelection.album(album.id))
    }
    #endif

    /// 将派生 Binding 中的状态写入延后到视图更新之后，避免 SwiftUI 的发布时机警告。
    private func updateAfterViewRefresh(_ action: @escaping () -> Void) {
        DispatchQueue.main.async(execute: action)
    }

    private func folderExpansionBinding(for folderID: AlbumFolder.ID) -> Binding<Bool> {
        Binding(
            get: { !collapsedFolderIDs.contains(folderID) },
            set: { expanded in
                updateAfterViewRefresh {
                    if expanded {
                        collapsedFolderIDs.remove(folderID)
                    } else {
                        collapsedFolderIDs.insert(folderID)
                    }
                }
            }
        )
    }

    private var activeError: String? {
        library.errorMessage ?? transfer.errorMessage
    }

    /// 构建应用主界面并连接导入、预览与删除流程。
    var body: some View {
        platformRoot
            .minFrameForDesktop(minWidth: 760, minHeight: 480)
            #if os(macOS)
            .onDrop(of: [.fileURL, .image, .movie, .video], isTargeted: $isDropTargeted) { providers in
                Task { await library.importDroppedItems(providers) }
                return true
            }
            .overlay {
                if isDropTargeted {
                    ZStack {
                        Color.accentColor.opacity(0.08)
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                            .padding(12)
                        VStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down.on.square")
                                .font(.system(size: 32))
                            Text(settings.text("drop.importHint"))
                                .font(.headline)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .allowsHitTesting(false)
                }
            }
            #endif
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.image, .movie],
            allowsMultipleSelection: true,
            onCompletion: importPhotos
        )
        .sheet(item: $transfer.incomingTransfer, onDismiss: { transfer.rejectIncoming() }) { _ in
            LANIncomingTransferSheet()
                .environmentObject(transfer)
                .environmentObject(settings)
        }
        .sheet(item: $previewedPhoto) { photo in
            PhotoDetailView(photo: photo)
                .environmentObject(library)
                .environmentObject(settings)
                .environmentObject(transfer)
        }
        #if os(macOS)
        .sheet(isPresented: $isShowingPhotosLibraryPicker) {
            PhotosLibraryPickerView()
                .environmentObject(library)
                .environmentObject(settings)
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $isShowingPhotosPicker) {
            SystemPhotosPicker { importSystemPhotos($0) }
        }
        .confirmationDialog(settings.text("action.import"), isPresented: $isShowingImportOptions, titleVisibility: .visible) {
            Button(settings.text("import.fromPhotos")) { isShowingPhotosPicker = true }
            Button(settings.text("import.fromFiles")) { isImporting = true }
            Button(settings.text("action.cancel"), role: .cancel) {}
        }
        #endif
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
                #if os(iOS)
                .padding(.bottom, 64)
                #endif
            }
        }
        .alert(settings.text("delete.title"), isPresented: $isConfirmingDeletion) {
            Button(settings.text("action.cancel"), role: .cancel) {
                library.cancelPendingDeletion()
            }
            Button(settings.text("action.delete"), role: .destructive) {
                let deletedIDs = library.pendingDeleteIDs
                library.confirmPendingDeletion()
                selectedPhotos.subtract(deletedIDs)
                if selectedPhotos.isEmpty { isSelectionMode = false }
                if let previewed = previewedPhoto, deletedIDs.contains(previewed.id) {
                    previewedPhoto = nil
                }
            }
        } message: {
            Text(settings.format("delete.message", library.pendingDeleteIDs.count))
        }
        .alert(settings.text("album.create.title"), isPresented: $isCreatingAlbum) {
            TextField(settings.text("album.namePlaceholder"), text: $newAlbumName)
            Button(settings.text("action.cancel"), role: .cancel) {
                newAlbumName = ""
                targetFolderForNewAlbum = nil
            }
            Button(settings.text("action.create")) { commitCreateAlbum() }
        }
        .alert(settings.text("album.rename.title"), isPresented: $isRenamingAlbum) {
            TextField(settings.text("album.namePlaceholder"), text: $renameAlbumName)
            Button(settings.text("action.cancel"), role: .cancel) { albumToRename = nil }
            Button(settings.text("action.save")) { commitRenameAlbum() }
        }
        .alert(item: $albumToDelete) { album in
            Alert(
                title: Text(settings.text("album.delete.title")),
                message: Text(settings.format("album.delete.message", album.name)),
                primaryButton: .destructive(Text(settings.text("album.delete"))) {
                    deleteAlbum(album)
                },
                secondaryButton: .cancel(Text(settings.text("action.cancel")))
            )
        }
        .alert(settings.text("folder.create.title"), isPresented: $isCreatingFolder) {
            TextField(settings.text("folder.namePlaceholder"), text: $newFolderName)
            Button(settings.text("action.cancel"), role: .cancel) { newFolderName = "" }
            Button(settings.text("action.create")) { commitCreateFolder() }
        }
        .alert(settings.text("folder.rename.title"), isPresented: $isRenamingFolder) {
            TextField(settings.text("folder.namePlaceholder"), text: $renameFolderName)
            Button(settings.text("action.cancel"), role: .cancel) { folderToRename = nil }
            Button(settings.text("action.save")) { commitRenameFolder() }
        }
        .alert(settings.text("folder.delete.title"), isPresented: $isConfirmingFolderDeletion) {
            Button(settings.text("action.cancel"), role: .cancel) { folderToDelete = nil }
            Button(settings.text("folder.deleteOnly")) {
                if let folder = folderToDelete { deleteFolder(folder, deleteAlbums: false) }
            }
            Button(settings.text("folder.deleteWithAlbums"), role: .destructive) {
                if let folder = folderToDelete { deleteFolder(folder, deleteAlbums: true) }
            }
        } message: {
            Text(settings.format(
                "folder.delete.message",
                folderToDelete?.name ?? "",
                folderToDelete?.albumIDs.count ?? 0
            ))
        }
        .alert(settings.text("error.title"), isPresented: $isShowingErrorAlert) {
            Button(settings.text("action.ok")) {
                library.errorMessage = nil
                transfer.errorMessage = nil
            }
        } message: {
            Text(activeError ?? settings.text("error.retry"))
        }
        .alert(settings.text("transfer.title"), isPresented: $isShowingStatusAlert) {
            Button(settings.text("action.ok")) { transfer.statusMessage = nil }
        } message: {
            Text(transfer.statusMessage ?? "")
        }
        .onAppear {
            selectedSection = .filter(settings.defaultView)
        }
        .onChange(of: library.errorMessage) { _, message in
            if message != nil { isShowingErrorAlert = true }
        }
        .onChange(of: transfer.errorMessage) { _, message in
            if message != nil { isShowingErrorAlert = true }
        }
        .onChange(of: transfer.statusMessage) { _, message in
            if message != nil { isShowingStatusAlert = true }
        }
        .onChange(of: library.pendingDeleteIDs) { _, ids in
            if !ids.isEmpty { isConfirmingDeletion = true }
        }
        .onChange(of: selectedSection) { _, newValue in
            selectedPhotos.removeAll()
            if case .lanTransfer = newValue { isSelectionMode = false }
        }
        .onChange(of: visiblePhotos.map(\.id)) { _, _ in
            let visibleIDs = Set(visiblePhotos.map(\.id))
            let pruned = selectedPhotos.intersection(visibleIDs)
            if pruned != selectedPhotos { selectedPhotos = pruned }
        }
        .overlay {
            if isShowingPresentation {
                AlbumPresentationView(photos: visiblePhotos) {
                    isShowingPresentation = false
                }
                .environmentObject(library)
                .environmentObject(settings)
                .ignoresSafeArea()
            }
        }
        #if os(macOS)
        .toolbar(isShowingPresentation ? .hidden : .automatic, for: .windowToolbar)
        #endif
    }

    @ViewBuilder
    private var platformRoot: some View {
        #if os(macOS)
        macOSRoot
        #else
        iOSRoot
        #endif
    }

    #if os(macOS)
    private var macOSRoot: some View {
        NavigationSplitView {
            List(selection: $selectedSection) {
                Section {
                    ForEach(settings.sidebarOrder) { filter in
                        Label(settings.text(filter.localizationKey), systemImage: filter.systemImage)
                            .badge(sidebarCount(for: .filter(filter)))
                            .tag(SidebarSelection.filter(filter))
                    }
                    .onMove { source, destination in
                        settings.moveSidebarFilter(from: source, to: destination)
                    }
                }

                Section {
                    Label(settings.text("album.uncategorized"), systemImage: "tray")
                        .badge(library.uncategorizedPhotoIDs.count)
                        .contentShape(Rectangle())
                        .dropDestination(for: String.self) { items, _ in
                            guard let item = items.first else { return false }
                            return moveAlbumToUngrouped(item)
                        } isTargeted: { targeted in
                            isUngroupedDropTargeted = targeted
                        }
                        .listRowBackground(
                            isUngroupedDropTargeted
                                ? Color.accentColor.opacity(0.14)
                                : Color.clear
                        )
                        .tag(SidebarSelection.uncategorized)

                    ForEach(library.ungroupedAlbums) { album in
                        sidebarAlbumRow(album)
                    }

                    ForEach(library.folders) { folder in
                        DisclosureGroup(isExpanded: folderExpansionBinding(for: folder.id)) {
                            ForEach(folder.albumIDs, id: \.self) { albumID in
                                if let album = library.albums.first(where: { $0.id == albumID }) {
                                    sidebarAlbumRow(album)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill")
                                Text(folder.name)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(folder.albumIDs.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button(settings.text("folder.createAlbum")) {
                                    startCreateAlbum(inFolder: folder.id)
                                }
                                Button(settings.text("folder.rename")) { startRenameFolder(folder) }
                                Button(settings.text("folder.delete"), role: .destructive) {
                                    folderToDelete = folder
                                    isConfirmingFolderDeletion = true
                                }
                            }
                            .dropDestination(for: String.self) { items, _ in
                                guard let item = items.first else { return false }
                                return handleFolderDrop(item, on: folder)
                            } isTargeted: { targeted in
                                highlightedFolderID = targeted ? folder.id : nil
                            }
                            .tag(SidebarSelection.folder(folder.id))
                        }
                        .listRowBackground(
                            highlightedFolderID == folder.id
                                ? Color.accentColor.opacity(0.14)
                                : Color.clear
                        )
                    }
                    .onMove { source, destination in
                        library.moveFolder(from: source, to: destination)
                    }
                } header: {
                    HStack {
                        Text(settings.text("sidebar.myAlbums"))
                        Spacer()
                        Button { startCreateFolder() } label: {
                            Image(systemName: "folder.badge.plus")
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 6)
                        .helpOnMacOS(settings.text("folder.create.title"))
                        Button { startCreateAlbum() } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 8)
                        .helpOnMacOS(settings.text("album.create.title"))
                    }
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { items, _ in
                        guard let item = items.first else { return false }
                        return moveAlbumToUngrouped(item)
                    } isTargeted: { targeted in
                        isUngroupedDropTargeted = targeted
                    }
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
    }
    #else
    private var iOSRoot: some View {
        TabView(selection: $iosTab) {
            NavigationStack {
                VStack(spacing: 0) {
                    mediaTypePicker
                    photoGridDetail
                }
            }
            .tabItem {
                Label(settings.text("tab.library"), systemImage: "square.grid.2x2")
            }
            .tag(IOSTab.library)

            NavigationStack {
                iOSAlbumsPage
            }
            .tabItem {
                Label(settings.text("tab.albums"), systemImage: "folder")
            }
            .tag(IOSTab.albums)

            NavigationStack {
                LANTransferView()
                    .environmentObject(transfer)
                    .environmentObject(settings)
                    .navigationTitle(settings.text("transfer.title"))
            }
            .tabItem {
                Label(settings.text("transfer.title"), systemImage: "dot.radiowaves.left.and.right")
            }
            .tag(IOSTab.transfer)

            NavigationStack {
                SettingsView()
                    .environmentObject(library)
                    .environmentObject(settings)
                    .environmentObject(transfer)
                    .navigationTitle(settings.text("settings.title"))
            }
            .tabItem {
                Label(settings.text("settings.title"), systemImage: "gearshape")
            }
            .tag(IOSTab.settings)
        }
        .onChange(of: iosTab) { _, tab in syncIOSSelection(for: tab) }
    }

    private var mediaTypePicker: some View {
        Picker("", selection: Binding(
            get: { selectedFilter ?? .allMedia },
            set: { selectedSection = .filter($0) }
        )) {
            ForEach(PhotoFilter.allCases) { filter in
                Text(settings.text(filter.localizationKey)).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.appWindowBackground)
    }

    private var iOSAlbumsPage: some View {
        List {
            Section {
                NavigationLink(value: SidebarSelection.uncategorized) {
                    Label(settings.text("album.uncategorized"), systemImage: "tray")
                        .badge(library.uncategorizedPhotoIDs.count)
                }
                ForEach(library.ungroupedAlbums) { album in
                    iosAlbumRow(album)
                }
                .onMove { source, destination in
                    library.moveUngroupedAlbum(from: source, to: destination)
                }
            } header: {
                HStack {
                    Text(settings.text("sidebar.myAlbums"))
                    Spacer()
                    Button { startCreateAlbum() } label: {
                        Image(systemName: "plus")
                    }
                }
            }

            Section {
                ForEach(library.folders) { folder in
                    DisclosureGroup(isExpanded: folderExpansionBinding(for: folder.id)) {
                        ForEach(folder.albumIDs, id: \.self) { albumID in
                            if let album = library.albums.first(where: { $0.id == albumID }) {
                                iosAlbumRow(album)
                            }
                        }
                        .onMove { source, destination in
                            library.moveAlbumsInFolder(folder.id, from: source, to: destination)
                        }
                    } label: {
                        HStack {
                            NavigationLink(value: SidebarSelection.folder(folder.id)) {
                                Label(folder.name, systemImage: "folder.fill")
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Text("\(folder.albumIDs.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button(settings.text("folder.createAlbum")) {
                                startCreateAlbum(inFolder: folder.id)
                            }
                            Button(settings.text("folder.rename")) { startRenameFolder(folder) }
                            Button(settings.text("folder.delete"), role: .destructive) {
                                folderToDelete = folder
                                isConfirmingFolderDeletion = true
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(settings.text("folder.title"))
                    Spacer()
                    Button { startCreateFolder() } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(settings.text("tab.albums"))
        .toolbar { EditButton() }
        .navigationDestination(for: SidebarSelection.self) { target in
            if case .folder(let folderID) = target {
                folderDetail(folderID)
            } else {
                photoGridDetail
                    .onAppear { selectedSection = target }
            }
        }
    }

    private func iosAlbumRow(_ album: Album) -> some View {
        NavigationLink(value: SidebarSelection.album(album.id)) {
            Label(album.name, systemImage: "folder")
                .badge(album.photoIDs.count)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { albumToDelete = album } label: {
                Label(settings.text("album.delete"), systemImage: "trash")
            }
            Button { startRenameAlbum(album) } label: {
                Label(settings.text("album.rename"), systemImage: "pencil")
            }
            .tint(Color.accentColor)
            if library.folder(containing: album.id) != nil {
                Button {
                    library.moveAlbum(album.id, toFolder: nil)
                } label: {
                    Label(settings.text("folder.ungrouped"), systemImage: "folder.badge.minus")
                }
            }
        }
        .draggable("album:\(album.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first else { return false }
            return moveAlbum(dragged: item, over: album)
        }
    }

    private func syncIOSSelection(for tab: IOSTab) {
        clearSelection()
        switch tab {
        case .library:
            if selectedFilter == nil { selectedSection = .filter(settings.defaultView) }
        case .albums:
            if selectedFilter != nil || selectedSection == .lanTransfer { selectedSection = .uncategorized }
        case .transfer:
            selectedSection = .lanTransfer
        case .settings:
            break
        }
    }
    #endif

    /// 根据侧边栏选择展示照片网格或局域网传输面板。
    @ViewBuilder
    private var transferDetail: some View {
        if selectedSection == .lanTransfer {
            LANTransferView()
                .environmentObject(transfer)
                .environmentObject(settings)
                .navigationTitle(settings.text("transfer.title"))
        } else if let folderID = selectedFolderID {
            folderDetail(folderID)
        } else {
            photoGridDetail
        }
    }

    private func folderDetail(_ folderID: AlbumFolder.ID) -> some View {
        let folder = library.folders.first(where: { $0.id == folderID })
        let albums = (folder?.albumIDs ?? []).compactMap { id in
            library.albums.first(where: { $0.id == id })
        }
        return FolderAlbumsView(
            albums: albums,
            coverURL: { album in
                guard let firstID = album.photoIDs.first,
                      let photo = library.photos.first(where: { $0.id == firstID }) else { return nil }
                return library.fileURL(for: photo)
            },
            createAction: { startCreateAlbum(inFolder: folderID) },
            openAlbum: { selectedSection = .album($0.id) }
        )
        .navigationTitle(folder?.name ?? settings.text("folder.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationSubtitleOnMacOS(settings.format("folder.albumsCount", albums.count))
    }

    private var photoGridDetail: some View {
        PhotoGridView(
            photos: visiblePhotos,
            selectedPhotos: $selectedPhotos,
            previewedPhoto: $previewedPhoto,
            isSelectionMode: $isSelectionMode,
            hasActiveFilters: settings.hasActiveFilters,
            emptyStateKind: emptyStateKind,
            groupingMode: settings.groupingMode,
            dateField: settings.dateField,
            hasSearchText: !searchText.isEmpty
        )
            .navigationTitle(navigationTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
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
                    .hideMenuIndicatorOnMacOS()
                    .helpOnMacOS(settings.text("action.filter"))

                    Menu {
                        sortMenuContent
                    } label: {
                        Label(
                            settings.text("action.viewAndSort"),
                            systemImage: settings.groupingMode == .none
                                ? "arrow.up.arrow.down"
                                : settings.groupingMode.systemImage
                        )
                    }
                    .hideMenuIndicatorOnMacOS()
                    .helpOnMacOS(settings.text("action.viewAndSort"))

                    if !visiblePhotos.isEmpty {
                        Menu {
                            Button(settings.text("action.selectAll")) { selectAllVisible() }
                            Button(settings.text("action.clearSelection"), action: clearSelection)
                                .disabled(selectedPhotos.isEmpty)
                            Button(settings.text("action.invertSelection")) { invertSelection() }
                        } label: {
                            Label(settings.text("action.selection"), systemImage: "checkmark.rectangle.stack")
                        }
                        .hideMenuIndicatorOnMacOS()
                        .helpOnMacOS(settings.text("action.selection"))
                    }

                    if !selectedPhotos.isEmpty {
                        Menu {
                            if !albumsAvailableToAdd.isEmpty {
                                Section(settings.text("album.addTo")) {
                                    groupedAlbumMenuItems(albumsAvailableToAdd) { albumID in
                                        library.addPhotos(selectedPhotos, toAlbumID: albumID)
                                    }
                                }
                            }
                            if !albumsAvailableToRemove.isEmpty {
                                Section(settings.text("album.removeFrom")) {
                                    groupedAlbumMenuItems(albumsAvailableToRemove) { albumID in
                                        library.removePhotos(selectedPhotos, fromAlbumID: albumID)
                                    }
                                }
                            }
                            Divider()
                            Button(settings.text("album.createAndAdd")) { startCreateAlbum() }
                        } label: {
                            Label(settings.text("album.menu"), systemImage: "folder.badge.plus")
                        }
                        .hideMenuIndicatorOnMacOS()
                        .helpOnMacOS(settings.text("album.addHelp"))
                    }

                    #if os(macOS)
                    if selectedPhotos.count == 1 && !isSelectionMode {
                        Button(action: previewSelectedPhoto) {
                            Label(settings.text("action.quickLook"), systemImage: "eye")
                        }
                        .helpOnMacOS(settings.text("action.quickLookSelected"))
                    }
                    #endif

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
                        .hideMenuIndicatorOnMacOS()
                        .helpOnMacOS(settings.text("action.sendHelp"))
                    }

                    if !selectedPhotos.isEmpty {
                        Button(role: .destructive) {
                            library.requestDeletePhotos(withIDs: selectedPhotos)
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
                        #if os(macOS)
                        Menu {
                            Button(settings.text("import.fromPhotos")) { isShowingPhotosLibraryPicker = true }
                            Button(settings.text("import.fromFiles")) { isImporting = true }
                        } label: {
                            Label(settings.text("action.import"), systemImage: "plus")
                        }
                        .hideMenuIndicatorOnMacOS()
                        .helpOnMacOS(settings.text("action.importHelp"))
                        #else
                        Button { isShowingImportOptions = true } label: {
                            Label(settings.text("action.import"), systemImage: "plus")
                        }
                        #endif
                    }

                    if let folderID = selectedFolderID {
                        Button { startCreateAlbum(inFolder: folderID) } label: {
                            Label(settings.text("folder.createAlbum"), systemImage: "folder.badge.plus")
                        }
                        .helpOnMacOS(settings.text("folder.createAlbum"))
                    }

                    if selectedAlbumID != nil || selectedSection == .uncategorized {
                        Button { isShowingPresentation = true } label: {
                            Label(settings.text("presentation.title"), systemImage: "play.rectangle")
                        }
                        .disabled(visiblePhotos.isEmpty)
                        .helpOnMacOS(settings.text("presentation.title"))
                    }
                }
            }
    }

    /// 与侧边栏一致的相簿层级菜单：未归组相簿在前，文件夹以子菜单呈现。
    @ViewBuilder
    private func groupedAlbumMenuItems(
        _ albums: [Album],
        action: @escaping (Album.ID) -> Void
    ) -> some View {
        let availableIDs = Set(albums.map(\.id))
        ForEach(library.ungroupedAlbums.filter { availableIDs.contains($0.id) }) { album in
            Button(album.name) { action(album.id) }
        }
        ForEach(library.folders) { folder in
            let folderAlbums = folder.albumIDs.compactMap { id in
                albums.first(where: { $0.id == id })
            }
            if !folderAlbums.isEmpty {
                Menu(folder.name) {
                    ForEach(folderAlbums) { album in
                        Button(album.name) { action(album.id) }
                    }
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

    /// 展示与排序菜单：分组方式、排序依据与升降序，设置会自动持久化。
    @ViewBuilder
    private var sortMenuContent: some View {
        Picker(settings.text("grouping.title"), selection: $settings.groupingMode) {
            ForEach(MediaGroupingMode.allCases) { mode in
                Text(settings.text(mode.localizationKey)).tag(mode)
            }
        }
        Divider()
        Picker(settings.text("dateField.title"), selection: $settings.dateField) {
            ForEach(MediaDateField.allCases) { field in
                Text(settings.text(field.localizationKey)).tag(field)
            }
        }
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

    #if os(iOS)
    /// 处理苹果相册选择器返回的临时文件并清理缓存。
    private func importSystemPhotos(_ result: Result<[URL], Error>) {
        isShowingPhotosPicker = false
        switch result {
        case .success(let urls):
            library.importPhotos(from: urls)
            for url in urls { try? FileManager.default.removeItem(at: url) }
        case .failure(let error):
            library.errorMessage = settings.format("error.openPicker", error.localizedDescription)
        }
    }
    #endif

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

    /// 打开当前唯一选中照片的大图预览。
    private func previewSelectedPhoto() {
        guard selectedPhotos.count == 1,
              let selectedID = selectedPhotos.first,
              let photo = library.photos.first(where: { $0.id == selectedID }) else { return }
        previewedPhoto = photo
    }

    // MARK: - 相簿管理

    private func startCreateAlbum(inFolder folderID: AlbumFolder.ID? = nil) {
        targetFolderForNewAlbum = folderID
        newAlbumName = ""
        isCreatingAlbum = true
    }

    private func commitCreateAlbum() {
        guard let album = library.createAlbum(name: newAlbumName) else { return }
        if let folderID = targetFolderForNewAlbum {
            library.moveAlbum(album.id, toFolder: folderID)
        }
        if !selectedPhotos.isEmpty {
            library.addPhotos(selectedPhotos, toAlbumID: album.id)
        }
        selectedSection = .album(album.id)
        clearSelection()
        newAlbumName = ""
        targetFolderForNewAlbum = nil
    }

    private func startRenameAlbum(_ album: Album) {
        albumToRename = album
        renameAlbumName = album.name
        isRenamingAlbum = true
    }

    private func commitRenameAlbum() {
        guard let album = albumToRename else { return }
        library.renameAlbum(id: album.id, to: renameAlbumName)
        albumToRename = nil
    }

    private func deleteAlbum(_ album: Album) {
        if selectedSection == .album(album.id) {
            selectedSection = .filter(.allMedia)
        }
        library.deleteAlbum(id: album.id)
        albumToDelete = nil
    }

    // MARK: - 文件夹管理

    private func startCreateFolder() {
        newFolderName = ""
        isCreatingFolder = true
    }

    private func commitCreateFolder() {
        guard library.createFolder(name: newFolderName) != nil else { return }
        newFolderName = ""
    }

    private func startRenameFolder(_ folder: AlbumFolder) {
        folderToRename = folder
        renameFolderName = folder.name
        isRenamingFolder = true
    }

    private func commitRenameFolder() {
        guard let folder = folderToRename else { return }
        library.renameFolder(id: folder.id, to: renameFolderName)
        folderToRename = nil
    }

    private func deleteFolder(_ folder: AlbumFolder, deleteAlbums: Bool) {
        if selectedSection == .folder(folder.id) {
            selectedSection = .filter(.allMedia)
        }
        if deleteAlbums {
            for albumID in folder.albumIDs {
                if selectedSection == .album(albumID) {
                    selectedSection = .filter(.allMedia)
                }
                library.deleteAlbum(id: albumID)
            }
        }
        library.deleteFolder(id: folder.id)
        folderToDelete = nil
    }
}

#Preview {
    ContentView()
        .environmentObject(PhotoLibrary())
        .environmentObject(AppSettings())
        .environmentObject(LANTransferService(library: PhotoLibrary()))
}

/// 侧边栏可选项目：资源分类、未分类、自建相簿或局域网传输面板。
private enum SidebarSelection: Hashable {
    case filter(PhotoFilter)
    case uncategorized
    case folder(AlbumFolder.ID)
    case album(Album.ID)
    case lanTransfer
}

/// 网格空状态所对应的上下文，用于给出更贴切的引导。
enum PhotoGridEmptyState {
    case library
    case videos
    case album
    case folder
    case uncategorized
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
                Text(settings.text("action.clearSelection"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .frame(maxWidth: 360)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 文件夹详情页：以封面卡片展示文件夹内的相簿，并提供新建相簿入口。
private struct FolderAlbumsView: View {
    let albums: [Album]
    let coverURL: (Album) -> URL?
    let createAction: () -> Void
    let openAlbum: (Album) -> Void

    @EnvironmentObject private var settings: AppSettings

    private let columns = [GridItem(.adaptive(minimum: 170), spacing: 18)]

    var body: some View {
        Group {
            if albums.isEmpty {
                ContentUnavailableView {
                    Label(settings.text("empty.folder.title"), systemImage: "folder.fill")
                } description: {
                    Text(settings.text("empty.folder.description"))
                } actions: {
                    Button(settings.text("folder.createAlbum"), action: createAction)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(albums) { album in
                            albumCard(album)
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appWindowBackground)
    }

    @ViewBuilder
    private func albumCard(_ album: Album) -> some View {
        let content = VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                if let url = coverURL(album), let image = loadPlatformImage(from: url) {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: "folder")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Text(album.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text("\(album.photoIDs.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())

        #if os(macOS)
        Button(action: { openAlbum(album) }) {
            content
        }
        .buttonStyle(.plain)
        #else
        NavigationLink(value: SidebarSelection.album(album.id)) {
            content
        }
        .buttonStyle(.plain)
        #endif
    }
}

private extension View {
    /// 保留原生菜单样式，只隐藏 macOS 工具栏菜单右侧的下拉箭头。
    @ViewBuilder
    func hideMenuIndicatorOnMacOS() -> some View {
        #if os(macOS)
        menuIndicator(.hidden)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// iOS 底部标签页。
private enum IOSTab: Hashable {
    case library
    case albums
    case transfer
    case settings
}
#endif
