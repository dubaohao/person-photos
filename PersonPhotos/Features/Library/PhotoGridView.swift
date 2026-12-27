import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 以自适应网格展示照片并处理多选、收藏与快速查看。
struct PhotoGridView: View {
    let photos: [PhotoItem]
    @Binding var selectedPhotos: Set<PhotoItem.ID>
    @Binding var previewedPhoto: PhotoItem?
    let isFavoritesView: Bool
    let hasSearchText: Bool

    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var transfer: LANTransferService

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
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    selectedPhotos = [photo.id]
                                    previewedPhoto = photo
                                }
                            )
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
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appWindowBackground)
    }

    @ViewBuilder
    private var emptyState: some View {
        if hasSearchText {
            ContentUnavailableView {
                Label(settings.text("empty.search.title"), systemImage: "magnifyingglass")
            } description: {
                Text(settings.text("empty.search.description"))
            }
        } else if isFavoritesView {
            ContentUnavailableView {
                Label(settings.text("empty.favorites.title"), systemImage: "heart")
            } description: {
                Text(settings.text("empty.favorites.description"))
            }
        } else {
            ContentUnavailableView {
                Label(settings.text("empty.library.title"), systemImage: "photo.on.rectangle.angled")
            } description: {
                Text(settings.text("empty.library.description"))
            }
        }
    }

    /// 支持普通单选和按住 Command 键的多选操作（iOS 无修饰键，按单选处理）。
    private func select(_ photo: PhotoItem) {
        if isMultiSelectModifierPressed {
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
                    if let image = loadPlatformImage(from: imageURL) {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9))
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
