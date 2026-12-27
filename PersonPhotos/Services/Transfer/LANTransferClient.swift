import Foundation
import Network

/// 通过 Bonjour 服务端点向另一台设备发起 HTTP 传输请求。
@MainActor
final class LANTransferClient {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private nonisolated let activeConnection = ConnectionBox()

    /// 主动中断当前进行中的请求，避免网络挂起时无法取消发送。
    func cancelActiveRequest() {
        activeConnection.take()?.cancel()
    }

    /// 读取对方设备信息，用于发送前确认连接可用。
    func deviceInfo(from peer: LANPeer) async throws -> LANDeviceInfo {
        let (_, data) = try await request("GET", "/info", to: peer.endpoint)
        return try decoder.decode(LANDeviceInfo.self, from: data)
    }

    /// 发送照片清单，等待对方确认或拒绝。
    func sendOffer(_ offer: LANTransferOffer, to peer: LANPeer) async throws -> LANTransferResponse {
        let body = try encoder.encode(offer)
        let (status, data) = try await request("POST", "/offer", body: body, to: peer.endpoint)
        if status == 403 {
            return try decoder.decode(LANTransferResponse.self, from: data)
        }
        try validate(status, data: data)
        return try decoder.decode(LANTransferResponse.self, from: data)
    }

    /// 上传单张照片的原始文件字节。
    func uploadPhoto(_ data: Data, transferID: String, index: Int, to peer: LANPeer) async throws {
        let (status, responseData) = try await request(
            "POST",
            "/photo",
            query: ["t": transferID, "i": String(index)],
            body: data,
            to: peer.endpoint
        )
        try validate(status, data: responseData)
    }

    /// 通知对方全部照片已送达，触发导入照片库。
    func completeTransfer(transferID: String, to peer: LANPeer) async throws {
        let (status, data) = try await request(
            "POST",
            "/complete",
            query: ["t": transferID],
            to: peer.endpoint
        )
        try validate(status, data: data)
    }

    /// 通知对方放弃本次传输并清理暂存文件。
    func cancelTransfer(transferID: String, to peer: LANPeer) async {
        _ = try? await request("POST", "/cancel", query: ["t": transferID], to: peer.endpoint)
    }

    private func validate(_ status: Int, data: Data) throws {
        guard (200..<300).contains(status) else {
            let reason = (try? decoder.decode(LANStatusResponse.self, from: data))?.error
            if status == 403 { throw LANTransferError.rejected(reason) }
            throw LANTransferError.serverError(status, reason)
        }
    }

    /// 向 Bonjour 服务端点发送一次 HTTP/1.1 请求并读取完整响应。
    private func request(
        _ method: String,
        _ path: String,
        query: [String: String] = [:],
        body: Data = Data(),
        to endpoint: NWEndpoint
    ) async throws -> (Int, Data) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        return try await withCheckedThrowingContinuation { continuation in
            var didFinish = false
            var didSend = false
            var buffer = Data()
            var headerEnd: Int?
            var contentLength: Int?
            var statusCode = 0

            func finish(_ result: Result<(Int, Data), Error>) {
                guard !didFinish else { return }
                didFinish = true
                activeConnection.clearIfSame(connection)
                connection.cancel()
                continuation.resume(with: result)
            }

            func parseHeaderIfNeeded() {
                guard headerEnd == nil,
                      let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return }
                let headerText = String(data: buffer[..<end.lowerBound], encoding: .utf8) ?? ""
                let lines = headerText.components(separatedBy: "\r\n")
                statusCode = lines.first?.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
                for line in lines.dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2,
                       parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                        contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces))
                    }
                }
                headerEnd = end.upperBound
            }

            func completeIfPossible(isComplete: Bool, error: Error?) {
                parseHeaderIfNeeded()
                if let headerEnd, let contentLength, buffer.count >= headerEnd + contentLength {
                    let bodyData = Data(buffer[headerEnd..<(headerEnd + contentLength)])
                    finish(.success((statusCode, bodyData)))
                    return
                }
                if let error {
                    finish(.failure(LANTransferError.underlying(error)))
                } else if isComplete {
                    finish(.failure(LANTransferError.invalidResponse))
                }
            }

            func readMore() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { content, _, isComplete, error in
                    Task { @MainActor in
                        guard !didFinish else { return }
                        if let content { buffer.append(content) }
                        completeIfPossible(isComplete: isComplete, error: error)
                        if !didFinish { readMore() }
                    }
                }
            }

            connection.stateUpdateHandler = { state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        guard !didSend else { return }
                        didSend = true
                        var uri = path
                        if !query.isEmpty {
                            let items = query.map { key, value in
                                let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
                                let encodedValue = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
                                return "\(encodedKey)=\(encodedValue)"
                            }
                            uri += "?\(items.joined(separator: "&"))"
                        }
                        var header = "\(method) \(uri) HTTP/1.1\r\n"
                        header += "Host: personphotos.local\r\n"
                        header += "Content-Length: \(body.count)\r\n"
                        header += "Connection: close\r\n\r\n"
                        var payload = Data(header.utf8)
                        payload.append(body)
                        connection.send(content: payload, completion: .contentProcessed { error in
                            Task { @MainActor in
                                if let error {
                                    finish(.failure(LANTransferError.underlying(error)))
                                }
                            }
                        })
                        readMore()
                    case .failed(let error):
                        finish(.failure(LANTransferError.underlying(error)))
                    case .cancelled:
                        finish(.failure(LANTransferError.canceled))
                    default:
                        break
                    }
                }
            }
            activeConnection.set(connection)
            connection.start(queue: .global(qos: .userInitiated))
        }
    }
}

/// 线程安全地保存当前请求连接，供取消发送时主动中断。
private final class ConnectionBox {
    private let lock = NSLock()
    private var current: NWConnection?

    func set(_ connection: NWConnection) {
        lock.lock()
        current = connection
        lock.unlock()
    }

    func clearIfSame(_ connection: NWConnection) {
        lock.lock()
        if current === connection { current = nil }
        lock.unlock()
    }

    func take() -> NWConnection? {
        lock.lock()
        let value = current
        current = nil
        lock.unlock()
        return value
    }
}
