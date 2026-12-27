import Foundation

/// 相册文件夹：只保存相簿 ID 引用，用于对相簿做轻量分组，不复制任何照片。
struct AlbumFolder: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var albumIDs: [Album.ID]
    let createdAt: Date
}
