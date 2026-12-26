import Foundation

/// 描述一张已导入照片及其持久化元数据。
struct PhotoItem: Identifiable, Codable, Hashable {
    let id: UUID
    let storedFileName: String
    let originalFileName: String
    let importedAt: Date
    var isFavorite: Bool

    /// 返回不包含扩展名的照片展示名称。
    var displayName: String {
        URL(fileURLWithPath: originalFileName).deletingPathExtension().lastPathComponent
    }
}
