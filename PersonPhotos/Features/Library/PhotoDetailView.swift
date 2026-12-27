import SwiftUI
import AVKit

/// 在独立预览窗口中展示照片原图和常用操作。
struct PhotoDetailView: View {
    let photo: PhotoItem

    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    private var currentPhoto: PhotoItem {
        library.photos.first(where: { $0.id == photo.id }) ?? photo
    }

    /// 构建可缩放的大图预览、照片信息和收藏工具栏。
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.appCanvasBackground

                if currentPhoto.isVideo {
                    VideoPreview(url: library.fileURL(for: currentPhoto))
                } else if let image = loadPlatformImage(from: library.fileURL(for: currentPhoto)) {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(24)
                } else {
                    ContentUnavailableView {
                        Label(settings.text("preview.unavailable.title"), systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(settings.text("preview.unavailable.description"))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(currentPhoto.originalFileName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(
                        settings.format(
                            "detail.importedAt",
                            currentPhoto.importedAt.formatted(
                                Date.FormatStyle(date: .long, time: .shortened, locale: settings.language.locale)
                            )
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    library.toggleFavorite(for: currentPhoto)
                } label: {
                    Label(
                        settings.text(currentPhoto.isFavorite ? "action.unfavorite" : "action.favorite"),
                        systemImage: currentPhoto.isFavorite ? "heart.fill" : "heart"
                    )
                }
            }
            .padding(18)
            .background(.bar)
        }
        .frame(minWidth: 640, minHeight: 480)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(settings.text("action.close")) { dismiss() }
            }
        }
    }
}

/// 持有 AVPlayer 实例，避免界面刷新时中断视频播放。
private struct VideoPreview: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { player = AVPlayer(url: url) }
            .onDisappear {
                player?.pause()
                player = nil
            }
    }
}
