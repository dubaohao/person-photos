import SwiftUI
import Photos
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

#if os(macOS)
/// macOS 系统「照片」库选择面板：浏览相簿、多选照片与视频并导入本地照片库。
struct PhotosLibraryPickerView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @State private var collections: [PHAssetCollection] = []
    @State private var scope: PhotosPickerScope = .all
    @State private var assets: [PHAsset] = []
    @State private var loadedCount: Int = 40
    @State private var selectedIDs: Set<String> = []
    @State private var thumbnails: [String: NSImage] = [:]
    @State private var failedThumbnailIDs: Set<String> = []
    @State private var retriedIDs: Set<String> = []
    @StateObject private var diagnostic = PhotoKitDiagnostic()
    @State private var retryToken: Int = 0
    @State private var hoveredID: String?
    @State private var isImporting = false

    private let imageManager = PHImageManager.default()
    private let gridSpacing: CGFloat = 10
    private let minimumCellSize: CGFloat = 110
    private let pageSize: Int = 40

    private var visibleAssets: [PHAsset] {
        Array(assets.prefix(loadedCount))
    }

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                sidebar
                    .frame(minWidth: 170, idealWidth: 190, maxWidth: 240)
                assetGrid
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack {
                if let errorMessage = library.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if !failedThumbnailIDs.isEmpty {
                    let detail = diagnostic.lastError ?? "no callback"
                    Text("\(settings.format("photosPicker.cloudHint", failedThumbnailIDs.count)) · auth=\(authorizationStatus.rawValue) · \(detail)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(settings.format("photosPicker.importCount", selectedIDs.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(settings.text("action.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(settings.text("action.import")) { importSelection() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedIDs.isEmpty || isImporting || !isAuthorized)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(width: 880, height: 600)
        .navigationTitle(settings.text("photosPicker.title"))
        .task { await requestAccess() }
        .onChange(of: scope) { _, _ in reloadAssets() }
    }

    private var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    private var sidebar: some View {
        List(selection: $scope) {
            Section {
                Label(settings.text("photosPicker.all"), systemImage: "photo.on.rectangle")
                    .tag(PhotosPickerScope.all)
                Label(settings.text("photosPicker.videos"), systemImage: "video")
                    .tag(PhotosPickerScope.videos)
            } header: {
                Text(settings.text("sidebar.albums"))
            }

            if !collections.isEmpty {
                Section {
                    ForEach(collections, id: \.localIdentifier) { collection in
                        Label(collection.localizedTitle ?? settings.text("sidebar.myAlbums"), systemImage: "folder")
                            .tag(PhotosPickerScope.album(collection.localIdentifier))
                    }
                } header: {
                    Text(settings.text("photosPicker.systemAlbums"))
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var scopeTitle: String {
        switch scope {
        case .all: settings.text("photosPicker.all")
        case .videos: settings.text("photosPicker.videos")
        case .album(let identifier):
            collections.first(where: { $0.localIdentifier == identifier })?.localizedTitle
                ?? settings.text("sidebar.myAlbums")
        }
    }

    private var gridHeader: some View {
        HStack(spacing: 12) {
            Text(scopeTitle)
                .font(.headline)
                .lineLimit(1)
            Text(settings.format("photosPicker.assetCount", assets.count))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
            Button(selectedIDs.isEmpty ? settings.text("action.selectAll") : settings.text("action.clearSelection")) {
                if selectedIDs.isEmpty {
                    selectedIDs = Set(assets.map(\.localIdentifier))
                } else {
                    selectedIDs.removeAll()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isAuthorized || assets.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var assetGrid: some View {
        VStack(spacing: 0) {
            gridHeader
                .frame(height: 44)
            Divider()
            Group {
                if !isAuthorized {
                    ContentUnavailableView {
                        Label(settings.text("photosPicker.denied.title"), systemImage: "lock.shield")
                    } description: {
                        Text(settings.text("photosPicker.denied.description"))
                    } actions: {
                        Button(settings.text("photosPicker.openSettings"), action: openPhotosPrivacySettings)
                    }
                } else if assets.isEmpty {
                    ContentUnavailableView {
                        Label(settings.text("photosPicker.empty"), systemImage: "photo")
                    } description: {
                        Text(settings.text("empty.library.description"))
                    }
                } else {
                    GeometryReader { geometry in
                        let usableWidth = max(200, geometry.size.width - 32)
                        let columnCount = max(1, Int((usableWidth + gridSpacing) / (minimumCellSize + gridSpacing)))
                        let cellSize = (usableWidth - gridSpacing * CGFloat(columnCount - 1)) / CGFloat(columnCount)
                        ScrollView {
                            LazyVGrid(
                                columns: Array(
                                    repeating: GridItem(.fixed(cellSize), spacing: gridSpacing),
                                    count: columnCount
                                ),
                                alignment: .center,
                                spacing: gridSpacing
                            ) {
                                ForEach(visibleAssets, id: \.localIdentifier) { asset in
                                    photosCell(asset, size: cellSize)
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity)

                            if visibleAssets.count < assets.count {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text(settings.format(
                                        "photosPicker.loadingMore",
                                        visibleAssets.count,
                                        assets.count
                                    ))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .task(id: loadedCount) { loadMore() }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func photosCell(_ asset: PHAsset, size: CGFloat) -> some View {
        let isSelected = selectedIDs.contains(asset.localIdentifier)
        let isHovered = hoveredID == asset.localIdentifier
        let isFailed = failedThumbnailIDs.contains(asset.localIdentifier)
        ZStack {
            Button {
                toggle(asset)
            } label: {
                ZStack(alignment: .topTrailing) {
                    if let image = thumbnails[asset.localIdentifier] {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.appControlBackground
                        Image(systemName: asset.mediaType == .video ? "film" : "photo")
                            .font(.title)
                            .foregroundStyle(.secondary)
                    }

                    if isSelected {
                        Color.accentColor.opacity(0.20)
                    }

                    if asset.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                            .padding(6)
                    }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .shadow(radius: 2)
                            .padding(6)
                    }

                    if asset.mediaType == .video {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.caption2)
                            Text(formattedDuration(asset.duration))
                                .font(.caption2.monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isSelected ? Color.accentColor : Color.primary.opacity(isHovered ? 0.22 : 0.06),
                            lineWidth: isSelected ? 2.5 : 1
                        )
                }
                .shadow(color: .black.opacity(isHovered ? 0.18 : 0.08), radius: isHovered ? 8 : 3, y: 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isFailed {
                Button {
                    failedThumbnailIDs.remove(asset.localIdentifier)
                    retriedIDs.insert(asset.localIdentifier)
                    retryToken += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .help(settings.text("photosPicker.retry"))
            }
        }
        .frame(width: size, height: size)
        .onHover { hovering in hoveredID = hovering ? asset.localIdentifier : nil }
        .task(id: "\(asset.localIdentifier)-\(retryToken)") { await loadThumbnail(for: asset) }
    }

    private func formattedDuration(_ duration: TimeInterval) -> String {
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - 数据加载与导入

    private func requestAccess() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorizationStatus = status == .notDetermined
            ? await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            : status
        guard isAuthorized else { return }
        loadCollections()
        reloadAssets()
    }

    private func loadCollections() {
        let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        collections = result.objects(at: IndexSet(0..<result.count))
            .sorted { ($0.localizedTitle ?? "") < ($1.localizedTitle ?? "") }
    }

    private func reloadAssets() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        switch scope {
        case .all:
            let result = PHAsset.fetchAssets(with: options)
            assets = result.objects(at: IndexSet(0..<result.count))
        case .videos:
            let result = PHAsset.fetchAssets(with: .video, options: options)
            assets = result.objects(at: IndexSet(0..<result.count))
        case .album(let identifier):
            guard let collection = collections.first(where: { $0.localIdentifier == identifier }) else {
                assets = []
                return
            }
            let result = PHAsset.fetchAssets(in: collection, options: options)
            assets = result.objects(at: IndexSet(0..<result.count))
        }
        loadedCount = min(pageSize, assets.count)
        selectedIDs.formIntersection(Set(assets.map(\.localIdentifier)))
    }

    private func loadMore() {
        guard loadedCount < assets.count else { return }
        loadedCount = min(loadedCount + pageSize, assets.count)
    }

    private func toggle(_ asset: PHAsset) {
        if selectedIDs.contains(asset.localIdentifier) {
            selectedIDs.remove(asset.localIdentifier)
        } else {
            selectedIDs.insert(asset.localIdentifier)
        }
    }

    private func loadThumbnail(for asset: PHAsset) async {
        let id = asset.localIdentifier
        guard thumbnails[id] == nil, !failedThumbnailIDs.contains(id) else { return }
        let scale = max(1, NSScreen.main?.backingScaleFactor ?? 2)
        let pixelSize: CGFloat = 140 * scale
        let targetSize = CGSize(width: pixelSize, height: pixelSize)
        let loader = PhotosThumbnailLoader.shared
        let forceDownload = retriedIDs.contains(id)

        func publish(_ image: NSImage) {
            Task { @MainActor in
                guard Self.isValidThumbnail(image) else { return }
                thumbnails[id] = image
                failedThumbnailIDs.remove(id)
            }
        }

        // 1) Live 图：直读 .photo 静帧资源，绕开实况缩略图生成。
        if asset.mediaSubtypes.contains(.photoLive),
           let resource = stillPhotoResource(for: asset) {
            if let data = await requestResourceData(resource, allowNetwork: false, timeout: 3),
               let image = downsampledImage(from: data, maxPixelSize: pixelSize) {
                publish(image)
                return
            }
            if let data = await requestResourceData(resource, allowNetwork: true, timeout: 25),
               let image = downsampledImage(from: data, maxPixelSize: pixelSize) {
                publish(image)
                return
            }
        }

        // 2) 本地快速缩略图
        if let quick = await loader.thumbnail(
            for: asset,
            targetSize: targetSize,
            allowNetwork: false,
            deliveryMode: .opportunistic,
            resizeMode: .fast,
            timeout: 2,
            diagnostic: diagnostic,
            useGate: true
        ) {
            publish(quick)
            // 3) 本地高清覆盖低清预览
            if let sharp = await loader.thumbnail(
                for: asset,
                targetSize: targetSize,
                allowNetwork: false,
                deliveryMode: .highQualityFormat,
                resizeMode: .none,
                timeout: 3,
                diagnostic: diagnostic,
                useGate: true
            ) {
                publish(sharp)
            }
            return
        }

        // 4) 本地无缓存：云端缩略图（首次自动取小图，点重试则按需下载静帧原图）
        if !forceDownload,
           let cloud = await loader.thumbnail(
               for: asset,
               targetSize: targetSize,
               allowNetwork: true,
               deliveryMode: .opportunistic,
               resizeMode: .fast,
               timeout: forceDownload ? 25 : 8,
               diagnostic: diagnostic,
               useGate: false
           ) {
            publish(cloud)
            if let sharp = await loader.thumbnail(
                for: asset,
                targetSize: targetSize,
                allowNetwork: true,
                deliveryMode: .highQualityFormat,
                resizeMode: .none,
                timeout: 5,
                diagnostic: diagnostic,
                useGate: false
            ) {
                publish(sharp)
            }
            return
        }

        // 5) 兜底：直接读取 .photo 资源
        if let resource = stillPhotoResource(for: asset),
           let data = await requestResourceData(resource, allowNetwork: true, timeout: 25),
           let fallback = downsampledImage(from: data, maxPixelSize: pixelSize) {
            publish(fallback)
            return
        }
        await MainActor.run { () -> Void in
            failedThumbnailIDs.insert(id)
        }
    }

    private static func isValidThumbnail(_ image: NSImage) -> Bool {
        image.size.width > 0 && image.size.height > 0 && !image.representations.isEmpty
    }

    private func importSelection() {
        isImporting = true
        let chosen = assets.filter { selectedIDs.contains($0.localIdentifier) }
        Task {
            var imageItems: [(data: Data, originalFileName: String)] = []
            var videoURLs: [URL] = []
            var temporaryURLs: [URL] = []
            for asset in chosen {
                if asset.mediaType == .video {
                    if let exported = try? await exportVideo(asset) {
                        videoURLs.append(exported.url)
                        if exported.isTemporary { temporaryURLs.append(exported.url) }
                    }
                } else if let item = try? await exportImage(asset) {
                    imageItems.append(item)
                }
            }
            if !imageItems.isEmpty { library.importPhotoData(imageItems) }
            if !videoURLs.isEmpty { library.importPhotos(from: videoURLs) }
            for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
            await MainActor.run { dismiss() }
        }
    }

    /// 精确挑选静帧资源（Live 图另有 pairedVideo，不能混用）。
    private func stillPhotoResource(for asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        return resources.first(where: { $0.type == .photo })
            ?? resources.first(where: { $0.type != .pairedVideo && !$0.uniformTypeIdentifier.contains("quicktime") })
    }

    private func requestResourceData(
        _ resource: PHAssetResource,
        allowNetwork: Bool,
        timeout: TimeInterval
    ) async -> Data? {
        await withPhotoKitTimeout(seconds: timeout) { completion in
            let lock = NSLock()
            var buffer = Data()
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = allowNetwork
            PHAssetResourceManager.default().requestData(
                for: resource,
                options: options,
                dataReceivedHandler: { chunk in
                    lock.lock()
                    buffer.append(chunk)
                    lock.unlock()
                },
                completionHandler: { error in
                    lock.lock()
                    let data = buffer
                    lock.unlock()
                    completion(error == nil ? data : nil)
                }
            )
        }
    }

    private func downsampledImage(from data: Data, maxPixelSize: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                  kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private func exportImage(_ asset: PHAsset) async throws -> (data: Data, originalFileName: String)? {
        guard let resource = stillPhotoResource(for: asset),
              let data = await requestResourceData(resource, allowNetwork: true, timeout: 60) else { return nil }
        let ext = detectedMediaExtension(data)
            ?? UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension
            ?? "jpg"
        let base = (resource.originalFilename as NSString).deletingPathExtension
        return (data, "\(base.isEmpty ? "照片" : base).\(ext)")
    }

    private func exportVideo(_ asset: PHAsset) async throws -> (url: URL, isTemporary: Bool)? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        let avAsset: AVAsset? = try await resumeOnceThrowing { completion in
            imageManager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let error = info?[PHImageErrorKey] as? Error {
                    completion(.failure(error))
                } else {
                    completion(.success(avAsset))
                }
            }
        }
        guard let avAsset else { return nil }
        if let urlAsset = avAsset as? AVURLAsset, urlAsset.url.isFileURL {
            return (urlAsset.url, false)
        }
        guard let exporter = AVAssetExportSession(asset: avAsset, presetName: AVAssetExportPresetPassthrough) else {
            return nil
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).mov", isDirectory: false)
        exporter.outputURL = destination
        exporter.outputFileType = .mov
        await exporter.export()
        guard exporter.status == .completed else {
            throw exporter.error ?? NSError(domain: "PersonPhotos", code: 3)
        }
        return (destination, true)
    }

    private func openPhotosPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") else { return }
        NSWorkspace.shared.open(url)
    }
}

private enum PhotosPickerScope: Hashable {
    case all
    case videos
    case album(String)
}

/// 保证 PhotoKit 回调只恢复 continuation 一次，避免多次回调触发 Swift 运行时崩溃。
private func resumeOnce<T>(_ body: (@escaping (T) -> Void) -> Void) async -> T {
    await withCheckedContinuation { continuation in
        let lock = NSLock()
        var finished = false
        body { value in
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            lock.unlock()
            continuation.resume(returning: value)
        }
    }
}

private func resumeOnceThrowing<T>(
    _ body: (@escaping (Result<T, Error>) -> Void) -> Void
) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        let lock = NSLock()
        var finished = false
        body { result in
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            lock.unlock()
            continuation.resume(with: result)
        }
    }
}

/// 限制同时发起的缩略图请求，避免大相簿一次打满 PhotoKit。
private final class ThumbnailRequestGate {
    private let limit: Int
    private let lock = NSLock()
    private var active = 0
    private var waiters: [() -> Void] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if active < limit {
                active += 1
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append { [weak self] in
                    guard let self else { return }
                    self.active += 1
                    self.lock.unlock()
                    continuation.resume()
                }
                lock.unlock()
            }
        }
    }

    func release() {
        lock.lock()
        if let next = waiters.first {
            waiters.removeFirst()
            next()
        } else {
            active -= 1
            lock.unlock()
        }
    }
}

/// 给可能不回调的 PhotoKit 请求加上超时保护，避免永久卡住队列。
private func withPhotoKitTimeout<T>(
    seconds: TimeInterval = 4,
    _ body: @escaping (@escaping (T?) -> Void) -> Void
) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let lock = NSLock()
        var finished = false
        func finish(_ value: T?) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            lock.unlock()
            continuation.resume(returning: value)
        }
        body { value in finish(value) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
            finish(nil)
        }
    }
}

/// 记录最近一次 PhotoKit 错误，方便直接定位授权或 iCloud 问题。
private final class PhotoKitDiagnostic: ObservableObject {
    @Published var lastError: String?
}

/// 单次 PhotoKit 缩略图请求，支持指定清晰度、是否允许下载与超时。
private final class PhotosThumbnailLoader {
    static let shared = PhotosThumbnailLoader()
    private init() {}
    private static let gate = ThumbnailRequestGate(limit: 8)
    private static let imageManager = PHImageManager.default()

    func thumbnail(
        for asset: PHAsset,
        targetSize: CGSize,
        allowNetwork: Bool,
        deliveryMode: PHImageRequestOptionsDeliveryMode,
        resizeMode: PHImageRequestOptionsResizeMode,
        timeout: TimeInterval,
        diagnostic: PhotoKitDiagnostic,
        useGate: Bool
    ) async -> NSImage? {
        if useGate { await Self.gate.acquire() }
        defer { if useGate { Self.gate.release() } }
        return await withPhotoKitTimeout(seconds: timeout) { completion in
            Task {
                let image = await resumeOnce { (finish: @escaping (NSImage?) -> Void) in
                    let options = PHImageRequestOptions()
                    options.isNetworkAccessAllowed = allowNetwork
                    options.deliveryMode = deliveryMode
                    options.resizeMode = resizeMode
                    Self.imageManager.requestImage(
                        for: asset,
                        targetSize: targetSize,
                        contentMode: .aspectFill,
                        options: options
                    ) { image, info in
                        if let error = info?[PHImageErrorKey] as? Error {
                            let message = "\(error.localizedDescription) (\(error._code))"
                            Task { @MainActor in diagnostic.lastError = message }
                            finish(nil)
                        } else if info?[PHImageCancelledKey] as? Bool == true {
                            finish(nil)
                        } else {
                            finish(image)
                        }
                    }
                }
                completion(image)
            }
        }
    }
}
#endif
