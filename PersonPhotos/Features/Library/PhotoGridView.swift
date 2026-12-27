import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 以自适应网格展示照片并处理多选、收藏与快速查看。
struct PhotoGridView: View {
    let photos: [PhotoItem]
    @Binding var selectedPhotos: Set<PhotoItem.ID>
    @Binding var previewedPhoto: PhotoItem?
    @Binding var isSelectionMode: Bool
    let hasActiveFilters: Bool
    let emptyStateKind: PhotoGridEmptyState
    let groupingMode: MediaGroupingMode
    let dateField: MediaDateField
    let hasSearchText: Bool

    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var transfer: LANTransferService

    @State private var cellFrames: [PhotoItem.ID: CGRect] = [:]
    @State private var marqueeStart: CGPoint?
    @State private var marqueeEnd: CGPoint?
    @State private var dragBaseSelection: Set<PhotoItem.ID> = []
    @State private var didMarquee = false

    /// macOS 可直接拖动框选；iOS 在长按进入多选后启用框选。
    private var isMarqueeEnabled: Bool {
#if os(macOS)
        true
#else
        isSelectionMode
#endif
    }

    private var marqueeRect: CGRect? {
        guard let start = marqueeStart, let end = marqueeEnd else { return nil }
        return CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    #if os(iOS)
    /// iPhone 采用三列紧贴的全屏网格，不留卡片间距与外边距。
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)
    }

    private var gridSpacing: CGFloat { 2 }
    private var gridPadding: CGFloat { 0 }
    #else
    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: settings.thumbnailSize, maximum: settings.thumbnailSize * 1.3),
                spacing: 20
            )
        ]
    }

    private var gridSpacing: CGFloat { 24 }
    private var gridPadding: CGFloat { 24 }
    #endif

    /// 按当前时间依据将照片归入年、月或日分组，分组顺序跟随当前排序方向。
    private var groupedPhotos: [PhotoGroup] {
        guard groupingMode != .none else { return [] }
        let calendar = Calendar.current
        var buckets: [Date: [PhotoItem]] = [:]
        var keys: [Date] = []

        for photo in photos {
            let components = calendar.dateComponents(
                [.year, .month, .day],
                from: photo.effectiveDate(for: dateField)
            )
            let keyComponents: DateComponents
            switch groupingMode {
            case .year: keyComponents = DateComponents(year: components.year)
            case .month: keyComponents = DateComponents(year: components.year, month: components.month)
            case .day: keyComponents = DateComponents(year: components.year, month: components.month, day: components.day)
            case .none: continue
            }
            guard let key = calendar.date(from: keyComponents) else { continue }
            if buckets[key] == nil { keys.append(key) }
            buckets[key, default: []].append(photo)
        }

        let ascending = settings.sortOrder == .ascending
        let locale = settings.language.locale
        return keys.sorted { ascending ? $0 < $1 : $0 > $1 }.map { key in
            let title: String
            switch groupingMode {
            case .year:
                title = key.formatted(Date.FormatStyle().year().locale(locale))
            case .month:
                title = key.formatted(Date.FormatStyle().year().month(.wide).locale(locale))
            case .day:
                title = key.formatted(Date.FormatStyle().year().month(.wide).day().locale(locale))
            case .none:
                title = ""
            }
            return PhotoGroup(id: key, title: title, photos: buckets[key] ?? [])
        }
    }

    /// 根据照片数量展示空状态或可滚动照片网格。
    var body: some View {
        Group {
            if photos.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: groupSectionSpacing) {
                        if groupingMode == .none {
                            LazyVGrid(columns: columns, spacing: gridSpacing) {
                                ForEach(photos) { photo in photoCell(photo) }
                            }
                        } else {
                            ForEach(groupedPhotos) { group in
                                VStack(alignment: .leading, spacing: gridSpacing) {
                                    groupHeader(group)
                                    LazyVGrid(columns: columns, spacing: gridSpacing) {
                                        ForEach(group.photos) { photo in photoCell(photo) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(gridPadding)
                }
                .coordinateSpace(name: "photoGrid")
                .scrollDisabled(isSelectionMode)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard isMarqueeEnabled else { return }
                            if marqueeStart == nil {
                                dragBaseSelection = isSelectionMode || isAdditiveModifierPressed
                                    ? selectedPhotos
                                    : []
                            }
                            marqueeStart = value.startLocation
                            marqueeEnd = value.location
                            if let marqueeRect { updateMarqueeSelection(marqueeRect) }
                        }
                        .onEnded { _ in
                            marqueeStart = nil
                            marqueeEnd = nil
                            if didMarquee {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    didMarquee = false
                                }
                            }
                        }
                )
                .overlay {
                    if let marqueeRect {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.accentColor.opacity(0.16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                            )
                            .frame(width: marqueeRect.width, height: marqueeRect.height)
                            .position(x: marqueeRect.midX, y: marqueeRect.midY)
                            .allowsHitTesting(false)
                    }
                }
                .onPreferenceChange(PhotoFrameKey.self) { frames in
                    if frames != cellFrames { cellFrames = frames }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appWindowBackground)
        .onChange(of: isSelectionMode) { _, active in
            if !active {
                marqueeStart = nil
                marqueeEnd = nil
            }
        }
    }

    #if os(iOS)
    private var groupSectionSpacing: CGFloat { 8 }

    @ViewBuilder
    private func groupHeader(_ group: PhotoGroup) -> some View {
        HStack(spacing: 6) {
            Text(group.title)
                .font(.subheadline.weight(.semibold))
            Text("\(group.photos.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appWindowBackground)
    }

    /// 全屏方形缩略图单元格，隐藏文字与卡片边框，让照片铺满屏幕。
    @ViewBuilder
    private func photoCell(_ photo: PhotoItem) -> some View {
        let isSelected = selectedPhotos.contains(photo.id)
        Button {
            select(photo)
        } label: {
            ZStack(alignment: .topTrailing) {
                if let image = loadPlatformThumbnail(
                    from: library.fileURL(for: photo),
                    isVideo: photo.isVideo
                ) {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.appControlBackground
                    Image(systemName: photo.isVideo ? "film" : "photo")
                        .font(.title)
                        .foregroundStyle(.secondary)
                }

                if photo.isVideo {
                    Image(systemName: "play.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
                if photo.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
                if isSelected {
                    ZStack(alignment: .topTrailing) {
                        Color.accentColor.opacity(0.28)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .shadow(radius: 2)
                            .padding(6)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(cellFrameReader(for: photo))
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                guard !isSelectionMode else { return }
                previewedPhoto = photo
            }
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                isSelectionMode = true
                select(photo)
            }
        )
        .contextMenu { photoContextMenu(photo) }
    }
    #else
    private var groupSectionSpacing: CGFloat { 28 }

    @ViewBuilder
    private func groupHeader(_ group: PhotoGroup) -> some View {
        HStack(spacing: 8) {
            Text(group.title)
                .font(.title3.weight(.semibold))
            Text("\(group.photos.count)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 4)
    }

    /// 构建单个照片单元格，平铺与分组模式共用。
    @ViewBuilder
    private func photoCell(_ photo: PhotoItem) -> some View {
        Button {
            select(photo)
        } label: {
            PhotoCell(
                photo: photo,
                imageURL: library.fileURL(for: photo),
                isSelected: selectedPhotos.contains(photo.id),
                showsDate: settings.showPhotoDate
            )
        }
        .buttonStyle(.plain)
        .background(cellFrameReader(for: photo))
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                guard !isSelectionMode else { return }
                previewedPhoto = photo
            }
        )
        .contextMenu { photoContextMenu(photo) }
    }
    #endif

    private func cellFrameReader(for photo: PhotoItem) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: PhotoFrameKey.self,
                value: [photo.id: proxy.frame(in: .named("photoGrid"))]
            )
        }
    }

    /// 与侧边栏一致的相簿层级：未归组相簿在前，文件夹作为子菜单。
    @ViewBuilder
    private func albumMenuItems(
        for photo: PhotoItem,
        action: @escaping (Album.ID) -> Void
    ) -> some View {
        if library.albums.isEmpty {
            Text(settings.text("album.emptyHint"))
        } else {
            ForEach(library.ungroupedAlbums) { album in
                Button {
                    action(album.id)
                } label: {
                    Label(
                        album.name,
                        systemImage: album.photoIDs.contains(photo.id) ? "checkmark" : "folder"
                    )
                }
            }
            ForEach(library.folders) { folder in
                Menu(folder.name) {
                    ForEach(folder.albumIDs, id: \.self) { albumID in
                        if let album = library.albums.first(where: { $0.id == albumID }) {
                            Button {
                                action(album.id)
                            } label: {
                                Label(
                                    album.name,
                                    systemImage: album.photoIDs.contains(photo.id) ? "checkmark" : "folder"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    /// 照片右键或长按菜单。
    @ViewBuilder
    private func photoContextMenu(_ photo: PhotoItem) -> some View {
        Button(settings.text("action.quickLook")) { previewedPhoto = photo }
        Button(settings.text(photo.isFavorite ? "action.unfavorite" : "action.favorite")) {
            library.toggleFavorite(for: photo)
        }
        Menu(settings.text("album.addTo")) {
            albumMenuItems(for: photo) { addContextPhoto(photo, toAlbumID: $0) }
        }
        Menu(settings.text("transfer.send")) {
            if transfer.peers.isEmpty {
                Text(settings.text("transfer.noPeers"))
            } else {
                ForEach(transfer.peers) { peer in
                    Button(peer.name) { sendContextPhoto(photo, to: peer) }
                }
            }
        }
        #if os(macOS)
        Button(settings.text("action.setWallpaper")) { setDesktopWallpaper(photo) }
        #endif
        Divider()
        Button(role: .destructive) {
            let ids = selectedPhotos.contains(photo.id) && selectedPhotos.count > 1
                ? selectedPhotos
                : [photo.id]
            library.requestDeletePhotos(withIDs: ids)
        } label: {
            Label(settings.text("action.delete"), systemImage: "trash")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if hasSearchText {
            ContentUnavailableView {
                Label(settings.text("empty.search.title"), systemImage: "magnifyingglass")
            } description: {
                Text(settings.text("empty.search.description"))
            }
        } else if hasActiveFilters {
            ContentUnavailableView {
                Label(settings.text("empty.filtered.title"), systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(settings.text("empty.filtered.description"))
            } actions: {
                Button(settings.text("action.resetFilters")) { settings.resetFilters() }
            }
        } else {
            switch emptyStateKind {
            case .videos:
                ContentUnavailableView {
                    Label(settings.text("empty.videos.title"), systemImage: "video")
                } description: {
                    Text(settings.text("empty.videos.description"))
                }
            case .album:
                ContentUnavailableView {
                    Label(settings.text("empty.album.title"), systemImage: "folder")
                } description: {
                    Text(settings.text("empty.album.description"))
                }
            case .folder:
                ContentUnavailableView {
                    Label(settings.text("empty.folder.title"), systemImage: "folder.fill")
                } description: {
                    Text(settings.text("empty.folder.description"))
                }
            case .uncategorized:
                ContentUnavailableView {
                    Label(settings.text("empty.uncategorized.title"), systemImage: "checkmark.circle")
                } description: {
                    Text(settings.text("empty.uncategorized.description"))
                }
            case .library:
                ContentUnavailableView {
                    Label(settings.text("empty.library.title"), systemImage: "photo.on.rectangle.angled")
                } description: {
                    Text(settings.text("empty.library.description"))
                }
            }
        }
    }

    /// 框选时把所有与矩形相交的照片加入当前选择集合。
    private func updateMarqueeSelection(_ rect: CGRect) {
        guard rect.width > 12 || rect.height > 12 else { return }
        didMarquee = true
        let hits = cellFrames.compactMap { id, frame -> PhotoItem.ID? in
            frame.intersects(rect) ? id : nil
        }
        selectedPhotos = dragBaseSelection.union(hits)
    }

    /// 普通点击直接打开预览；长按、Command 或框选才进入多选，避免底部出现选择条。
    private func select(_ photo: PhotoItem) {
        guard !didMarquee else { return }
        if isSelectionMode || isMultiSelectModifierPressed {
            if selectedPhotos.contains(photo.id) {
                selectedPhotos.remove(photo.id)
            } else {
                selectedPhotos.insert(photo.id)
            }
        } else {
            previewedPhoto = photo
        }
    }

    #if os(macOS)
    /// 将当前照片设为所有显示器的桌面壁纸。
    private func setDesktopWallpaper(_ photo: PhotoItem) {
        do {
            try applyDesktopWallpaper(url: library.fileURL(for: photo))
        } catch {
            library.errorMessage = settings.format("error.setWallpaper", error.localizedDescription)
        }
    }
    #endif

    /// 右键归类时，若照片属于多选集合则一并归类全部选中照片。
    private func addContextPhoto(_ photo: PhotoItem, toAlbumID id: Album.ID) {
        let ids: Set<PhotoItem.ID> = selectedPhotos.contains(photo.id) && selectedPhotos.count > 1
            ? selectedPhotos
            : [photo.id]
        library.addPhotos(ids, toAlbumID: id)
    }

    /// 右键发送时，若照片属于多选集合则一并发送全部选中照片。
    private func sendContextPhoto(_ photo: PhotoItem, to peer: LANPeer) {
        let items = selectedPhotos.contains(photo.id) && selectedPhotos.count > 1
            ? library.photos.filter { selectedPhotos.contains($0.id) }
            : [photo]
        transfer.send(photos: items, to: peer)
    }

    /// 当前是否按住多选修饰键。
    private var isMultiSelectModifierPressed: Bool {
#if os(macOS)
        NSEvent.modifierFlags.contains(.command)
#else
        false
#endif
    }

    /// 框选时是否保留已有选择（Shift / Command 或 iOS 多选状态）。
    private var isAdditiveModifierPressed: Bool {
#if os(macOS)
        NSEvent.modifierFlags.contains([.shift, .command])
#else
        false
#endif
    }
}

/// 绘制网格中的单张照片、名称、日期和收藏标记。
private struct PhotoCell: View {
    let photo: PhotoItem
    let imageURL: URL
    let isSelected: Bool
    let showsDate: Bool

    @EnvironmentObject private var settings: AppSettings

    /// 构建照片缩略图和元信息卡片。
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.appControlBackground)
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let image = loadPlatformThumbnail(from: imageURL, isVideo: photo.isVideo) {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                } else {
                    Image(systemName: photo.isVideo ? "film" : "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .bottomLeading) {
                    if photo.isVideo {
                        Image(systemName: "play.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.42), in: Circle())
                            .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if photo.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.callout)
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(.black.opacity(0.42), in: Circle())
                            .padding(9)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                }
                .shadow(color: .black.opacity(isSelected ? 0.16 : 0.08), radius: 5, y: 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(photo.displayName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showsDate {
                    Text(
                        photo.effectiveDate(for: settings.dateField).formatted(
                            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: settings.language.locale)
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(5)
        .background(isSelected ? Color.accentColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel(
            "\(photo.displayName)\(photo.isFavorite ? settings.text("accessibility.favorite") : "")"
        )
        .accessibilityHint(settings.text("accessibility.preview"))
    }
}

/// 按导入时间划分的照片分组。
private struct PhotoGroup: Identifiable {
    let id: Date
    let title: String
    let photos: [PhotoItem]
}

/// 收集每张照片卡片在网格坐标系中的矩形，用于拖动框选。
private struct PhotoFrameKey: PreferenceKey {
    static var defaultValue: [PhotoItem.ID: CGRect] = [:]

    static func reduce(value: inout [PhotoItem.ID: CGRect], nextValue: () -> [PhotoItem.ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
