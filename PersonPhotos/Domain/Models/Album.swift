import Foundation

/// 用户自建相簿：仅保存照片 ID 引用，不复制照片文件，支持一张照片归属多个相簿。
struct Album: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var photoIDs: Set<PhotoItem.ID>
    let createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        photoIDs: Set<PhotoItem.ID> = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.photoIDs = photoIDs
        self.createdAt = createdAt
    }
}
