import SwiftUI
import AVKit
import ImageIO
import UniformTypeIdentifiers

/// 在独立预览窗口中展示照片原图和常用操作。
struct PhotoDetailView: View {
    let photo: PhotoItem

    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var transfer: LANTransferService
    @Environment(\.dismiss) private var dismiss
    @State private var metadata = MediaInfo()
    @State private var showInfo = false
    @State private var isConfirmingDeletion = false

    private var currentPhoto: PhotoItem {
        library.photos.first(where: { $0.id == photo.id }) ?? photo
    }

    /// 图片铺满，名字与时间半透明浮在图上，点「信息」再展开详情浮层。
    var body: some View {
        GeometryReader { geometry in
            previewArea(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(minWidth: 560, minHeight: 480)
        .task(id: currentPhoto.id) {
            metadata = await MediaInfoLoader.load(
                url: library.fileURL(for: currentPhoto),
                isVideo: currentPhoto.isVideo,
                settings: settings
            )
        }
        .alert(settings.text("delete.title"), isPresented: $isConfirmingDeletion) {
            Button(settings.text("action.cancel"), role: .cancel) {}
            Button(settings.text("action.delete"), role: .destructive) { deletePhoto() }
        } message: {
            Text(settings.format("delete.message", 1))
        }
    }

    private func previewArea(width: CGFloat, height: CGFloat) -> some View {
        let image = currentPhoto.isVideo ? nil : loadPlatformImage(from: library.fileURL(for: currentPhoto))
        return ZStack {
            Color.appCanvasBackground
            if currentPhoto.isVideo {
                VideoPreview(url: library.fileURL(for: currentPhoto))
            } else if let image {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                ContentUnavailableView {
                    Label(settings.text("preview.unavailable.title"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(settings.text("preview.unavailable.description"))
                }
            }
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                overlayAction(
                    currentPhoto.isFavorite ? "heart.fill" : "heart",
                    tint: currentPhoto.isFavorite ? .pink : .primary,
                    label: settings.text(currentPhoto.isFavorite ? "action.unfavorite" : "action.favorite")
                ) {
                    library.toggleFavorite(for: currentPhoto)
                }

                sendOverlayButton

                #if os(macOS)
                overlayAction(
                    "photo.on.rectangle",
                    tint: .primary,
                    label: settings.text("action.setWallpaper")
                ) {
                    do {
                        try applyDesktopWallpaper(url: library.fileURL(for: currentPhoto))
                    } catch {
                        library.errorMessage = settings.format("error.setWallpaper", error.localizedDescription)
                    }
                }
                #endif

                overlayAction("trash", tint: .primary, label: settings.text("action.delete")) {
                    isConfirmingDeletion = true
                }

                overlayAction("xmark", tint: .primary, label: settings.text("action.close")) {
                    dismiss()
                }
            }
            .padding(16)
        }
        .overlay(alignment: .bottom) {
            VStack(alignment: .trailing, spacing: 10) {
                if showInfo {
                    infoOverlay
                }
                HStack(alignment: .bottom, spacing: 12) {
                    if !showInfo {
                        captionOverlay
                    }
                    Spacer(minLength: 0)
                    infoToggleButton
                }
            }
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .animation(.easeInOut(duration: 0.2), value: showInfo)
    }

    private var infoToggleButton: some View {
        overlayAction(
            showInfo ? "info.circle.fill" : "info.circle",
            tint: showInfo ? Color.accentColor : .primary,
            label: settings.text("detail.info")
        ) {
            withAnimation(.easeInOut(duration: 0.2)) { showInfo.toggle() }
        }
    }

    /// 默认浮层：只展示文件名与时间。
    private var captionOverlay: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(currentPhoto.originalFileName)
                .font(.headline)
                .lineLimit(2)
                .textSelection(.enabled)
            Text(
                currentPhoto.effectiveDate(for: settings.dateField).formatted(
                    Date.FormatStyle(date: .long, time: .shortened, locale: settings.language.locale)
                )
            )
            .font(.caption)
            .opacity(0.8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 380, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
    }

    /// 点击「信息」后展开的半透明详情浮层。
    private var infoOverlay: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(settings.text("detail.info.title"))
                        .font(.headline)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showInfo = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .padding(6)
                            .background(.ultraThinMaterial, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .helpOnMacOS(settings.text("action.close"))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(currentPhoto.originalFileName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .textSelection(.enabled)
                    if let capturedAt = currentPhoto.capturedAt {
                        Text(settings.format(
                            "detail.capturedAt",
                            capturedAt.formatted(
                                Date.FormatStyle(date: .long, time: .shortened, locale: settings.language.locale)
                            )
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Text(settings.format(
                        "detail.importedAt",
                        currentPhoto.importedAt.formatted(
                            Date.FormatStyle(date: .long, time: .shortened, locale: settings.language.locale)
                        )
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if let note = currentPhoto.note, !note.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(settings.text("detail.info.note"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(note)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }

                ForEach(metadata.sections) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(section.rows) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(row.title)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Text(row.value)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .frame(maxWidth: 340, maxHeight: 320)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    /// 独立绘制圆形背景，避免 macOS 原生 Menu 按钮样式吞掉 label 的毛玻璃背景。
    private var sendOverlayButton: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
            Menu {
                sendMenuContent
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
                    .padding(10)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            #if os(macOS)
            .menuIndicator(.hidden)
            #endif
            .helpOnMacOS(settings.text("transfer.send"))
        }
        .frame(width: 40, height: 40)
    }

    private func overlayActionIcon(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.title3)
            .foregroundStyle(tint)
            .padding(10)
            .background(.ultraThinMaterial, in: Circle())
            .overlay {
                Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
            .contentShape(Circle())
    }

    private func overlayAction(
        _ name: String,
        tint: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            overlayActionIcon(name, tint: tint)
        }
        .buttonStyle(.plain)
        .helpOnMacOS(label)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var sendMenuContent: some View {
        if transfer.peers.isEmpty {
            Text(settings.text("transfer.noPeers"))
            Button(settings.text("action.refresh")) { transfer.refreshPeers() }
        } else {
            ForEach(transfer.peers) { peer in
                Button {
                    transfer.send(photos: [currentPhoto], to: peer)
                } label: {
                    Label(peer.name, systemImage: "laptopcomputer.and.iphone")
                }
            }
        }
    }

    private func deletePhoto() {
        library.deletePhotos(withIDs: [currentPhoto.id])
        dismiss()
    }
}

private struct MediaInfoRow: Identifiable {
    let id = UUID()
    let title: String
    let value: String
}

private struct MediaInfoSection: Identifiable {
    let id = UUID()
    let title: String
    let rows: [MediaInfoRow]
}

private struct MediaInfo {
    var sections: [MediaInfoSection] = []
}

/// 从文件属性、ImageIO EXIF 与 AVFoundation 轨道中读取媒体信息。
private enum MediaInfoLoader {
    @MainActor
    static func load(url: URL, isVideo: Bool, settings: AppSettings) async -> MediaInfo {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        var fileRows: [MediaInfoRow] = [
            .init(title: settings.text("detail.info.name"), value: url.lastPathComponent),
            .init(title: settings.text("detail.info.size"), value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file)),
            .init(title: settings.text("detail.info.format"), value: formatDescription(url: url))
        ]
        var sections: [MediaInfoSection] = []

        if isVideo {
            let asset = AVURLAsset(url: url)
            let duration = CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero)
            if duration.isFinite && duration > 0 {
                fileRows.append(.init(title: settings.text("detail.info.duration"), value: formattedDuration(duration)))
            }
            if let track = try? await asset.loadTracks(withMediaType: .video).first {
                let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
                let transform = (try? await track.load(.preferredTransform)) ?? .identity
                let size = naturalSize.applying(transform)
                let width = Int(abs(size.width)), height = Int(abs(size.height))
                if width > 0 && height > 0 {
                    fileRows.append(.init(title: settings.text("detail.info.dimensions"), value: "\(width) × \(height)"))
                }
                if let description = try? await track.load(.formatDescriptions).first {
                    let codec = CMFormatDescriptionGetMediaSubType(description)
                    fileRows.append(.init(title: settings.text("detail.info.codec"), value: fourCCString(codec)))
                }
            }
            sections.append(.init(title: settings.text("detail.info.file"), rows: fileRows))
            return MediaInfo(sections: sections)
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            sections.append(.init(title: settings.text("detail.info.file"), rows: fileRows))
            return MediaInfo(sections: sections)
        }

        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        if width > 0 && height > 0 {
            fileRows.append(.init(title: settings.text("detail.info.dimensions"), value: "\(width) × \(height)"))
        }
        sections.append(.init(title: settings.text("detail.info.file"), rows: fileRows))

        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        var exifRows: [MediaInfoRow] = []

        let make = stringValue(tiff[kCGImagePropertyTIFFMake])
        let model = stringValue(tiff[kCGImagePropertyTIFFModel])
        let camera = [make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if !camera.isEmpty {
            exifRows.append(.init(title: settings.text("detail.info.camera"), value: camera))
        }

        let lensMake = stringValue(exif[kCGImagePropertyExifLensMake])
        let lensModel = stringValue(exif[kCGImagePropertyExifLensModel])
            ?? stringValue(aux[kCGImagePropertyExifAuxLensModel])
            ?? stringValue(aux[kCGImagePropertyExifAuxLensID])
        let lens = [lensMake, lensModel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if !lens.isEmpty {
            exifRows.append(.init(title: settings.text("detail.info.lens"), value: lens))
        }

        if let focal = numberValue(exif[kCGImagePropertyExifFocalLength]) {
            exifRows.append(.init(title: settings.text("detail.info.focalLength"), value: String(format: "%.1f mm", focal)))
        }
        if let aperture = numberValue(exif[kCGImagePropertyExifFNumber]) {
            exifRows.append(.init(title: settings.text("detail.info.aperture"), value: String(format: "f/%.1f", aperture)))
        }
        if let exposure = numberValue(exif[kCGImagePropertyExifExposureTime]) {
            exifRows.append(.init(title: settings.text("detail.info.shutter"), value: formattedShutter(exposure)))
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first {
            exifRows.append(.init(title: settings.text("detail.info.iso"), value: "\(iso.intValue)"))
        }
        if let bias = numberValue(exif[kCGImagePropertyExifExposureBiasValue]) {
            exifRows.append(.init(title: settings.text("detail.info.exposureBias"), value: String(format: "%+.1f EV", bias)))
        }
        if let captured = parseExifDate(
            stringValue(exif[kCGImagePropertyExifDateTimeOriginal])
                ?? stringValue(tiff[kCGImagePropertyTIFFDateTime])
        ) {
            exifRows.append(.init(
                title: settings.text("detail.info.capturedAt"),
                value: captured.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: settings.language.locale))
            ))
        }

        if !exifRows.isEmpty {
            sections.append(.init(title: settings.text("detail.info.exif"), rows: exifRows))
        }
        return MediaInfo(sections: sections)
    }

    private static func stringValue(_ value: Any?) -> String? {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func numberValue(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func formatDescription(url: URL) -> String {
        guard !url.pathExtension.isEmpty else { return "—" }
        return UTType(filenameExtension: url.pathExtension)?.localizedDescription ?? url.pathExtension.uppercased()
    }

    private static func formattedShutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        return seconds < 1
            ? "1/\(max(1, Int((1 / seconds).rounded()))) s"
            : String(format: "%.1f s", seconds)
    }

    private static func formattedDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func parseExifDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: value)
    }

    private static func fourCCString(_ value: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)
        ]
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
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
