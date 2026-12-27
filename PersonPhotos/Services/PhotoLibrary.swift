import Foundation
import UniformTypeIdentifiers

/// 管理本地照片文件、收藏状态与元数据持久化。
@MainActor
final class PhotoLibrary: ObservableObject {
    @Published private(set) var photos: [PhotoItem] = []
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

    /// 创建本地照片库并读取已经保存的照片元数据。
    init() {
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        libraryDirectory = applicationSupport.appendingPathComponent("PersonPhotos", isDirectory: true)
        createLibraryDirectory()
        loadPhotos()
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
                importedPhotos.append(
                    PhotoItem(
                        id: UUID(),
                        storedFileName: storedFileName,
                        originalFileName: url.lastPathComponent,
                        importedAt: Date(),
                        isFavorite: false,
                        isVideo: Self.isVideoFile(url)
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
                importedPhotos.append(
                    PhotoItem(
                        id: UUID(),
                        storedFileName: storedFileName,
                        originalFileName: entry.originalFileName,
                        importedAt: Date(),
                        isFavorite: false,
                        isVideo: Self.isVideoFileName(entry.originalFileName)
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
}
