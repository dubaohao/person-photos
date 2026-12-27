import Foundation
import UniformTypeIdentifiers

/// 管理本地照片文件、收藏状态与元数据持久化。
@MainActor
final class PhotoLibrary: ObservableObject {
    @Published private(set) var photos: [PhotoItem] = []
    @Published private(set) var albums: [Album] = []
    @Published var errorMessage: String?

    private let fileManager = FileManager.default
    private let libraryDirectory: URL
    private var sizeCache: [UUID: Int64] = [:]

    /// 照片库根目录，供设置页展示和在访达中打开。
    var location: URL { libraryDirectory }

    private var photosDirectory: URL {
        libraryDirectory.appendingPathComponent("Photos", isDirectory: true)
    }

    private var manifestURL: URL {
        libraryDirectory.appendingPathComponent("photos.json", isDirectory: false)
    }

    private var albumsURL: URL {
        libraryDirectory.appendingPathComponent("albums.json", isDirectory: false)
    }

    /// 尚未归入任何自建相簿的照片 ID；随导入与归类自动变化。
    var uncategorizedPhotoIDs: Set<PhotoItem.ID> {
        let categorized = albums.reduce(into: Set<PhotoItem.ID>()) { $0.formUnion($1.photoIDs) }
        return Set(photos.map(\.id)).subtracting(categorized)
    }

    /// 创建本地照片库并读取已经保存的照片与相簿元数据。
    init() {
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        libraryDirectory = applicationSupport.appendingPathComponent("PersonPhotos", isDirectory: true)
        createLibraryDirectory()
        loadPhotos()
        loadAlbums()
    }

    /// 返回某张照片在当前照片库中的本地文件地址。
    func fileURL(for photo: PhotoItem) -> URL {
        photosDirectory.appendingPathComponent(photo.storedFileName, isDirectory: false)
    }

    /// 返回并缓存照片或视频文件的字节大小，用于筛选与排序。
    func fileSize(for photo: PhotoItem) -> Int64 {
        if let cached = sizeCache[photo.id] { return cached }
        let size = (try? fileManager.attributesOfItem(atPath: fileURL(for: photo).path)[.size] as? NSNumber)?.int64Value ?? 0
        sizeCache[photo.id] = size
        return size
    }

    /// 将用户选择的图片复制到应用照片库，并保存对应元数据。
    func importPhotos(from urls: [URL]) {
        var importedPhotos: [PhotoItem] = []

        for url in urls {
            let hasSecurityAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasSecurityAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            do {
                let storedFileName = "\(UUID().uuidString).\(url.pathExtension)"
                let destination = photosDirectory.appendingPathComponent(storedFileName, isDirectory: false)
                try fileManager.copyItem(at: url, to: destination)
                let isVideo = Self.isVideoFile(url)
                importedPhotos.append(
                    PhotoItem(
                        id: UUID(),
                        storedFileName: storedFileName,
                        originalFileName: url.lastPathComponent,
                        importedAt: Date(),
                        capturedAt: extractCapturedAt(from: destination, isVideo: isVideo),
                        isFavorite: false,
                        isVideo: isVideo
                    )
                )
            } catch {
                errorMessage = AppLocalization.format(
                    "error.import",
                    url.lastPathComponent,
                    error.localizedDescription
                )
            }
        }

        guard !importedPhotos.isEmpty else { return }
        photos.append(contentsOf: importedPhotos)
        photos.sort { $0.importedAt > $1.importedAt }
        sizeCache.removeAll()
        savePhotos()
    }

    /// 将局域网接收后暂存在照片库内的文件移入正式目录并登记元数据。
    /// 返回实际导入的照片数量。
    func importStagedPhotos(_ staged: [(fileURL: URL, originalFileName: String)]) -> Int {
        var importedPhotos: [PhotoItem] = []

        for entry in staged {
            let ext = (entry.originalFileName as NSString).pathExtension
            let storedFileName = ext.isEmpty
                ? UUID().uuidString
                : "\(UUID().uuidString).\(ext)"
            let destination = photosDirectory.appendingPathComponent(storedFileName, isDirectory: false)

            do {
                try fileManager.moveItem(at: entry.fileURL, to: destination)
                let isVideo = Self.isVideoFileName(entry.originalFileName)
                importedPhotos.append(
                    PhotoItem(
                        id: UUID(),
                        storedFileName: storedFileName,
                        originalFileName: entry.originalFileName,
                        importedAt: Date(),
                        capturedAt: extractCapturedAt(from: destination, isVideo: isVideo),
                        isFavorite: false,
                        isVideo: isVideo
                    )
                )
            } catch {
                errorMessage = AppLocalization.format(
                    "error.import",
                    entry.originalFileName,
                    error.localizedDescription
                )
            }
        }

        guard !importedPhotos.isEmpty else { return 0 }
        photos.append(contentsOf: importedPhotos)
        photos.sort { $0.importedAt > $1.importedAt }
        sizeCache.removeAll()
        savePhotos()
        return importedPhotos.count
    }

    /// 直接从内存数据导入照片或视频，用于拖放中的图片数据。
    func importPhotoData(_ items: [(data: Data, originalFileName: String)]) {
        var importedPhotos: [PhotoItem] = []

        for item in items {
            let detected = detectedMediaExtension(item.data)
            let ext = detected ?? (item.originalFileName as NSString).pathExtension
            let storedFileName = ext.isEmpty
                ? UUID().uuidString
                : "\(UUID().uuidString).\(ext)"
            let destination = photosDirectory.appendingPathComponent(storedFileName, isDirectory: false)

            do {
                try item.data.write(to: destination, options: .atomic)
                let isVideo = detected == "mov"
                    || (detected == nil && Self.isVideoFileName(item.originalFileName))
                importedPhotos.append(
                    PhotoItem(
                        id: UUID(),
                        storedFileName: storedFileName,
                        originalFileName: item.originalFileName,
                        importedAt: Date(),
                        capturedAt: extractCapturedAt(from: destination, isVideo: isVideo),
                        isFavorite: false,
                        isVideo: isVideo
                    )
                )
            } catch {
                errorMessage = AppLocalization.format(
                    "error.import",
                    item.originalFileName,
                    error.localizedDescription
                )
            }
        }

        guard !importedPhotos.isEmpty else { return }
        photos.append(contentsOf: importedPhotos)
        photos.sort { $0.importedAt > $1.importedAt }
        sizeCache.removeAll()
        savePhotos()
    }

    #if os(macOS)
    /// 导入从「照片」App 或访达拖入的项目，支持文件地址与图片数据两种形式。
    func importDroppedItems(_ providers: [NSItemProvider]) async {
        var scopedURLs: [(url: URL, shouldStop: Bool)] = []
        var dataItems: [(data: Data, originalFileName: String)] = []

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let item = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier),
               let url = resolveDroppedURL(item),
               isSupportedMediaURL(url) {
                let shouldStop = url.startAccessingSecurityScopedResource()
                scopedURLs.append((url, shouldStop))
            } else if let type = provider.registeredTypeIdentifiers
                .compactMap({ UTType($0) })
                .first(where: { $0.conforms(to: .image) || $0.conforms(to: .movie) || $0.conforms(to: .video) }),
               let data = try? await loadDroppedData(from: provider, typeIdentifier: type.identifier) {
                let ext = type.preferredFilenameExtension ?? "jpg"
                let baseName = (provider.suggestedName as NSString?)?.deletingPathExtension ?? "导入照片"
                dataItems.append((data, "\(baseName).\(ext)"))
            }
        }

        defer {
            for entry in scopedURLs where entry.shouldStop {
                entry.url.stopAccessingSecurityScopedResource()
            }
        }

        if !scopedURLs.isEmpty {
            importPhotos(from: scopedURLs.map(\.url))
        }
        if !dataItems.isEmpty {
            importPhotoData(dataItems)
        }
    }

    private func loadDroppedData(from provider: NSItemProvider, typeIdentifier: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(
                        throwing: NSError(domain: "PersonPhotos", code: 2, userInfo: [
                            NSLocalizedDescriptionKey: "Missing dropped data"
                        ])
                    )
                }
            }
        }
    }

    private func resolveDroppedURL(_ item: Any?) -> URL? {
        if let url = item as? URL { return url }
        if let data = item as? Data {
            var stale = false
            return try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
        }
        return nil
    }

    private func isSupportedMediaURL(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return true }
        return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
    }
    #endif

    /// 切换指定照片的收藏状态并立即持久化。
    func toggleFavorite(for photo: PhotoItem) {
        guard let index = photos.firstIndex(where: { $0.id == photo.id }) else { return }
        photos[index].isFavorite.toggle()
        savePhotos()
    }

    /// 删除指定照片的文件和元数据，并保留未能删除的其他项目。
    func deletePhotos(withIDs ids: Set<PhotoItem.ID>) {
        var deletedIDs: Set<PhotoItem.ID> = []

        for photo in photos where ids.contains(photo.id) {
            do {
                let fileURL = fileURL(for: photo)
                if fileManager.fileExists(atPath: fileURL.path) {
                    try fileManager.removeItem(at: fileURL)
                }
                deletedIDs.insert(photo.id)
            } catch {
                errorMessage = AppLocalization.format(
                    "error.delete",
                    photo.originalFileName,
                    error.localizedDescription
                )
            }
        }

        photos.removeAll { deletedIDs.contains($0.id) }
        for id in deletedIDs { sizeCache.removeValue(forKey: id) }
        savePhotos()

        if !deletedIDs.isEmpty {
            albums = albums.map { album in
                var updated = album
                updated.photoIDs.subtract(deletedIDs)
                return updated
            }
            saveAlbums()
        }
    }

    // MARK: - 相簿管理

    /// 新建自定义相簿；名称为空时返回 nil。
    @discardableResult
    func createAlbum(name: String) -> Album? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let album = Album(name: trimmed)
        albums.append(album)
        saveAlbums()
        return album
    }

    /// 重命名指定相簿。
    func renameAlbum(id: Album.ID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = albums.firstIndex(where: { $0.id == id }) else { return }
        var updated = albums
        updated[index].name = trimmed
        albums = updated
        saveAlbums()
    }

    /// 删除相簿定义，不删除其中的照片文件。
    func deleteAlbum(id: Album.ID) {
        guard albums.contains(where: { $0.id == id }) else { return }
        albums.removeAll { $0.id == id }
        saveAlbums()
    }

    /// 按拖动结果调整相簿在侧边栏中的顺序。
    func moveAlbum(from source: IndexSet, to destination: Int) {
        var updated = albums
        updated.move(fromOffsets: source, toOffset: destination)
        albums = updated
        saveAlbums()
    }

    /// 将照片加入指定相簿，支持一张照片归属多个相簿。
    func addPhotos(_ photoIDs: Set<PhotoItem.ID>, toAlbumID id: Album.ID) {
        guard !photoIDs.isEmpty, let index = albums.firstIndex(where: { $0.id == id }) else { return }
        var updated = albums
        updated[index].photoIDs.formUnion(photoIDs)
        albums = updated
        saveAlbums()
    }

    /// 将照片从指定相簿移除，不影响照片本体或其他相簿。
    func removePhotos(_ photoIDs: Set<PhotoItem.ID>, fromAlbumID id: Album.ID) {
        guard !photoIDs.isEmpty, let index = albums.firstIndex(where: { $0.id == id }) else { return }
        var updated = albums
        updated[index].photoIDs.subtract(photoIDs)
        albums = updated
        saveAlbums()
    }

    /// 按文件扩展名判断是否为视频，用于照片与视频混合导入。
    private static func isVideoFile(_ url: URL) -> Bool {
        isVideoFileName(url.lastPathComponent)
    }

    private static func isVideoFileName(_ fileName: String) -> Bool {
        guard let type = UTType(filenameExtension: (fileName as NSString).pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }

    /// 创建保存照片库文件所需的目录。
    private func createLibraryDirectory() {
        do {
            try fileManager.createDirectory(at: photosDirectory, withIntermediateDirectories: true)
        } catch {
            errorMessage = AppLocalization.format("error.createLibrary", error.localizedDescription)
        }
    }

    /// 从 JSON 清单读取照片元数据；首次启动时保留空照片库。
    private func loadPhotos() {
        guard fileManager.fileExists(atPath: manifestURL.path) else { return }

        do {
            let data = try Data(contentsOf: manifestURL)
            photos = try JSONDecoder().decode([PhotoItem].self, from: data)
                .sorted { $0.importedAt > $1.importedAt }
            backfillCapturedAt()
        } catch {
            errorMessage = AppLocalization.format("error.loadLibrary", error.localizedDescription)
        }
    }

    /// 为旧版导入、缺少拍摄时间的照片从文件 EXIF 中补填一次。
    private func backfillCapturedAt() {
        var updated = false
        for index in photos.indices where photos[index].capturedAt == nil {
            let url = fileURL(for: photos[index])
            guard fileManager.fileExists(atPath: url.path) else { continue }
            if let captured = extractCapturedAt(from: url, isVideo: photos[index].isVideo) {
                photos[index].capturedAt = captured
                updated = true
            }
        }
        if updated { savePhotos() }
    }

    /// 读取相簿清单，并清理其中已不存在的照片引用。
    private func loadAlbums() {
        guard fileManager.fileExists(atPath: albumsURL.path) else { return }
        do {
            let data = try Data(contentsOf: albumsURL)
            let decoded = try JSONDecoder().decode([Album].self, from: data)
            let existingIDs = Set(photos.map(\.id))
            albums = decoded.map { album in
                var cleaned = album
                cleaned.photoIDs.formIntersection(existingIDs)
                return cleaned
            }
        } catch {
            errorMessage = AppLocalization.format("error.loadLibrary", error.localizedDescription)
        }
    }

    /// 使用原子写入保存当前照片元数据，避免中途写入损坏清单。
    private func savePhotos() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(photos)
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            errorMessage = AppLocalization.format("error.saveLibrary", error.localizedDescription)
        }
    }

    /// 使用原子写入保存相簿清单。
    private func saveAlbums() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(albums)
            try data.write(to: albumsURL, options: .atomic)
        } catch {
            errorMessage = AppLocalization.format("error.saveLibrary", error.localizedDescription)
        }
    }
}
