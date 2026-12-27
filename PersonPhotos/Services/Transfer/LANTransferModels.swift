import Foundation
import Network

/// 局域网传输的服务类型与 TXT 记录键名。
enum LANTransferProtocol {
    static let serviceType = "_personphotos._tcp."
    static let serviceDomain = "local."
    static let deviceIDKey = "deviceID"
    /// /photo 请求边收边落盘，不设体积上限；仅限制 JSON 控制请求避免异常内存占用。
    static let maxControlBodyBytes = 16 * 1024 * 1024
}

/// 局域网内一台运行本应用的设备信息。
struct LANDeviceInfo: Codable, Equatable {
    let id: String
    let name: String
}

/// 单张待传输照片的描述信息，供接收方在确认时查看。
struct LANPhotoDescriptor: Codable, Equatable {
    let originalFileName: String
    let byteCount: Int
}

/// 发起传输时的请求体。
struct LANTransferOffer: Codable {
    let transferID: String
    let sender: LANDeviceInfo
    let photos: [LANPhotoDescriptor]

    var totalBytes: Int { photos.reduce(0) { $0 + $1.byteCount } }
}

/// 接收方对传输请求的答复。
struct LANTransferResponse: Codable {
    let accepted: Bool
    let reason: String?
}

/// 普通请求的统一答复。
struct LANStatusResponse: Codable {
    let ok: Bool
    let error: String?
}

/// Bonjour 发现的一台附近设备及其可连接端点。
struct LANPeer: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
}

/// 一次正在进行的发送或接收的进度快照。
struct LANTransferProgress: Identifiable {
    let id: String
    let peerName: String
    let photoCount: Int
    let completedCount: Int
    let bytes: Int
    let totalBytes: Int

    var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(bytes) / Double(totalBytes))
    }
}

/// 等待接收方确认的传入传输请求。
final class LANIncomingTransfer: Identifiable {
    let id: String
    let offer: LANTransferOffer
    let peer: LANPeer
    var decide: ((URL?) -> Void)?

    init(offer: LANTransferOffer, peer: LANPeer, decide: ((URL?) -> Void)? = nil) {
        self.id = offer.transferID
        self.offer = offer
        self.peer = peer
        self.decide = decide
    }
}

/// 局域网传输过程中产生的错误。
enum LANTransferError: LocalizedError {
    case unreachable
    case rejected(String?)
    case serverError(Int, String?)
    case invalidResponse
    case canceled
    case underlying(Error)

    var errorDescription: String? {
        switch self {
        case .unreachable:
            return AppLocalization.text("error.lan.unreachable")
        case .rejected(let reason):
            return reason ?? AppLocalization.text("error.lan.rejected")
        case .serverError(let status, let reason):
            return String(format: AppLocalization.text("error.lan.server"), status, reason ?? "")
        case .invalidResponse:
            return AppLocalization.text("error.lan.invalidResponse")
        case .canceled:
            return AppLocalization.text("error.lan.canceled")
        case .underlying(let error):
            return error.localizedDescription
        }
    }
}
