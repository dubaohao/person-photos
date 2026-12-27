import Foundation

/// 描述一张已导入照片及其持久化元数据。
struct PhotoItem: Identifiable, Codable, Hashable {
    let id: UUID
    let storedFileName: String
    let originalFileName: String
    let importedAt: Date
    var capturedAt: Date?
    var isFavorite: Bool
    var isVideo: Bool = false
    /// 用户在相簿演示或详情中填写的备注。
    var note: String?

    init(
        id: UUID,
        storedFileName: String,
        originalFileName: String,
        importedAt: Date,
        capturedAt: Date? = nil,
        isFavorite: Bool,
        isVideo: Bool = false,
        note: String? = nil
    ) {
        self.id = id
        self.storedFileName = storedFileName
        self.originalFileName = originalFileName
        self.importedAt = importedAt
        self.capturedAt = capturedAt
        self.isFavorite = isFavorite
        self.isVideo = isVideo
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, storedFileName, originalFileName, importedAt, capturedAt, isFavorite, isVideo, note
    }

    /// 兼容旧版照片清单中缺少 `isVideo` 字段的记录。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        storedFileName = try container.decode(String.self, forKey: .storedFileName)
        originalFileName = try container.decode(String.self, forKey: .originalFileName)
        importedAt = try container.decode(Date.self, forKey: .importedAt)
        capturedAt = try container.decodeIfPresent(Date.self, forKey: .capturedAt)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isVideo = try container.decodeIfPresent(Bool.self, forKey: .isVideo) ?? false
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }

    /// 返回不包含扩展名的照片展示名称。
    var displayName: String {
        URL(fileURLWithPath: originalFileName).deletingPathExtension().lastPathComponent
    }

    /// 按用户选择的时间依据返回有效日期；缺少拍摄时间时回退到导入时间。
    func effectiveDate(for field: MediaDateField) -> Date {
        switch field {
        case .importedAt: importedAt
        case .capturedAt: capturedAt ?? importedAt
        }
    }
}
