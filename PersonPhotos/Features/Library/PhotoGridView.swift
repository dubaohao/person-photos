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
    let isVideosView: Bool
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

    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: settings.thumbnailSize, maximum: settings.thumbnailSize * 1.3),
                spacing: 20
            )
        ]
    }

    /// 根据照片数量展示空状态或可滚动照片网格。
    var body: some View {
        Group {
            if photos.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(photos) { photo in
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
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: PhotoFrameKey.self,
                                        value: [photo.id: proxy.frame(in: .named("photoGrid"))]
                                    )
                                }
                            )
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    guard !isSelectionMode else { return }
                                    selectedPhotos = [photo.id]
                                    previewedPhoto = photo
                                }
                            )
#if os(iOS)
                            .simultaneousGesture(
                                LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                                    isSelectionMode = true
                                    select(photo)
                                }
                            )
#endif
                            .contextMenu {
                                Button(settings.text("action.quickLook")) { previewedPhoto = photo }
                                Button(settings.text(photo.isFavorite ? "action.unfavorite" : "action.favorite")) {
                                    library.toggleFavorite(for: photo)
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
                            }
                        }
                    }
                    .padding(24)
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
        } else if isVideosView {
            ContentUnavailableView {
                Label(settings.text("empty.videos.title"), systemImage: "video")
            } description: {
                Text(settings.text("empty.videos.description"))
            }
        } else {
            ContentUnavailableView {
                Label(settings.text("empty.library.title"), systemImage: "photo.on.rectangle.angled")
            } description: {
                Text(settings.text("empty.library.description"))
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

    /// 支持单选、长按多选、框选与按住 Command 键的多选操作。
    private func select(_ photo: PhotoItem) {
        guard !didMarquee else { return }
        if isSelectionMode || isMultiSelectModifierPressed {
            if selectedPhotos.contains(photo.id) {
                selectedPhotos.remove(photo.id)
            } else {
                selectedPhotos.insert(photo.id)
            }
        } else {
            selectedPhotos = [photo.id]
        }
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
                        photo.importedAt.formatted(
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

/// 收集每张照片卡片在网格坐标系中的矩形，用于拖动框选。
private struct PhotoFrameKey: PreferenceKey {
    static var defaultValue: [PhotoItem.ID: CGRect] = [:]

    static func reduce(value: inout [PhotoItem.ID: CGRect], nextValue: () -> [PhotoItem.ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
