import Foundation
import Network

/// 传输服务端的事件回调，全部在主线程执行。
@MainActor
protocol LANTransferServerDelegate: AnyObject {
    /// 收到传输请求；返回暂存目录表示接受，返回 nil 表示拒绝。
    func transferServer(_ server: LANTransferServer, didReceive offer: LANTransferOffer, from peer: LANPeer) async -> URL?
    /// 一张照片已完整写入暂存目录。
    func transferServer(_ server: LANTransferServer, didReceivePhoto descriptor: LANPhotoDescriptor, transferID: String, receivedBytes: Int)
    /// 全部照片接收完毕，由代理提交到照片库。
    func transferServer(_ server: LANTransferServer, didFinishTransfer transferID: String, descriptors: [LANPhotoDescriptor]) -> Bool
    /// 传输被取消或中断，清理暂存目录。
    func transferServer(_ server: LANTransferServer, didCancelTransfer transferID: String)
}

/// 通过 NWListener 提供局域网 HTTP 服务，并通过 Bonjour 宣告自身。
@MainActor
final class LANTransferServer {
    private let deviceInfo: LANDeviceInfo
    private weak var delegate: LANTransferServerDelegate?
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var handlers: [ObjectIdentifier: LANHTTPConnection] = [:]
    private var sessions: [String: TransferSession] = [:]
    private(set) var port: UInt16?

    private struct TransferSession {
        let offer: LANTransferOffer
        let peer: LANPeer
        let tempDirectory: URL
        var receivedIndices: Set<Int> = []
        var receivedBytes: Int = 0
    }

    init(deviceInfo: LANDeviceInfo, delegate: LANTransferServerDelegate? = nil) {
        self.deviceInfo = deviceInfo
        self.delegate = delegate
    }

    /// 启动监听并注册 Bonjour 服务；重复调用不会创建多个监听。
    func start() {
        guard listener == nil else { return }

        let txtRecord = NetService.data(fromTXTRecord: [
            LANTransferProtocol.deviceIDKey: Data(deviceInfo.id.utf8)
        ])
        let service = NWListener.Service(
            name: deviceInfo.name,
            type: LANTransferProtocol.serviceType,
            domain: LANTransferProtocol.serviceDomain,
            txtRecord: txtRecord
        )

        do {
            let newListener = try NWListener(using: .tcp)
            newListener.service = service
            newListener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.port = newListener.port?.rawValue
                    case .failed, .cancelled:
                        if self?.listener === newListener {
                            self?.listener = nil
                            self?.port = nil
                        }
                    default:
                        break
                    }
                }
            }
            newListener.start(queue: .global(qos: .userInitiated))
            listener = newListener
        } catch {
            listener = nil
            port = nil
        }
    }

    /// 停止监听并清理所有进行中的传输。
    func stop() {
        listener?.cancel()
        listener = nil
        port = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        handlers.removeAll()
        for transferID in Array(sessions.keys) { discard(transferID) }
    }

    /// 为指定照片的上传请求返回暂存文件路径。
    fileprivate func stagingFileURL(transferID: String, index: Int) -> URL? {
        guard let session = sessions[transferID],
              index >= 0, index < session.offer.photos.count else { return nil }
        return session.tempDirectory.appendingPathComponent("\(index).photo", isDirectory: false)
    }

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                Task { @MainActor in
                    if let self { self.connections.removeValue(forKey: ObjectIdentifier(connection)) }
                }
            }
        }
        connections[ObjectIdentifier(connection)] = connection
        let handler = LANHTTPConnection(connection: connection, server: self)
        handler.onFinish = { [weak self] in
            self?.handlers.removeValue(forKey: ObjectIdentifier(connection))
        }
        handlers[ObjectIdentifier(connection)] = handler
        handler.start()
    }

    fileprivate func handle(_ request: LANHTTPRequest, body: Data?, bodyFileURL: URL?, from connection: NWConnection) async {
        let responder = LANHTTPResponder(connection: connection)

        switch (request.method, request.path) {
        case ("GET", "/info"):
            responder.sendJSON(deviceInfo, status: 200)

        case ("POST", "/offer"):
            guard let body,
                  let offer = try? JSONDecoder().decode(LANTransferOffer.self, from: body),
                  !offer.photos.isEmpty else {
                responder.sendStatus(400, error: "invalid_offer")
                return
            }
            let peer = LANPeer(
                id: offer.sender.id,
                name: offer.sender.name,
                endpoint: NWEndpoint.service(
                    name: offer.sender.name,
                    type: LANTransferProtocol.serviceType,
                    domain: LANTransferProtocol.serviceDomain,
                    interface: nil
                )
            )
            guard let tempDirectory = await delegate?.transferServer(self, didReceive: offer, from: peer) else {
                responder.sendJSON(LANTransferResponse(accepted: false, reason: "rejected"), status: 403)
                return
            }
            sessions[offer.transferID] = TransferSession(
                offer: offer,
                peer: peer,
                tempDirectory: tempDirectory
            )
            responder.sendJSON(LANTransferResponse(accepted: true, reason: nil), status: 200)

        case ("POST", "/photo"):
            guard let transferID = request.query["t"],
                  let index = request.query["i"].flatMap(Int.init),
                  var session = sessions[transferID],
                  let bodyFileURL else {
                responder.sendStatus(404, error: "unknown_transfer")
                return
            }
            guard index >= 0 && index < session.offer.photos.count else {
                responder.sendStatus(400, error: "invalid_index")
                return
            }
            let descriptor = session.offer.photos[index]
            let fileSize = (try? FileManager.default.attributesOfItem(atPath: bodyFileURL.path)[.size] as? NSNumber)?.intValue ?? 0
            guard fileSize == descriptor.byteCount else {
                try? FileManager.default.removeItem(at: bodyFileURL)
                responder.sendStatus(400, error: "size_mismatch")
                return
            }
            session.receivedIndices.insert(index)
            session.receivedBytes += fileSize
            sessions[transferID] = session
            delegate?.transferServer(self, didReceivePhoto: descriptor, transferID: transferID, receivedBytes: session.receivedBytes)
            responder.sendStatus(200, error: nil)

        case ("POST", "/complete"):
            guard let transferID = request.query["t"], let session = sessions[transferID] else {
                responder.sendStatus(404, error: "unknown_transfer")
                return
            }
            guard session.receivedIndices.count == session.offer.photos.count else {
                responder.sendStatus(400, error: "incomplete")
                return
            }
            let success = delegate?.transferServer(
                self,
                didFinishTransfer: transferID,
                descriptors: session.offer.photos
            ) ?? false
            sessions.removeValue(forKey: transferID)
            responder.sendStatus(success ? 200 : 500, error: success ? nil : "import_failed")

        case ("POST", "/cancel"):
            if let transferID = request.query["t"] { discard(transferID) }
            responder.sendStatus(200, error: nil)

        default:
            responder.sendStatus(404, error: "not_found")
        }
    }

    fileprivate func discard(_ transferID: String) {
        guard let session = sessions.removeValue(forKey: transferID) else { return }
        try? FileManager.default.removeItem(at: session.tempDirectory)
        delegate?.transferServer(self, didCancelTransfer: transferID)
    }
}

/// 解析后的 HTTP 请求头信息。
private struct LANHTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let contentLength: Int
}

/// 负责读取单个 HTTP/1.1 请求（连接级，无 keep-alive）。
@MainActor
private final class LANHTTPConnection {
    private let connection: NWConnection
    private weak var server: LANTransferServer?
    var onFinish: (() -> Void)?
    private var buffer = Data()
    private var request: LANHTTPRequest?
    private var bodyData = Data()
    private var bodyFileHandle: FileHandle?
    private var bodyFileURL: URL?
    private var bodyReceived = 0
    private var isClosed = false

    init(connection: NWConnection, server: LANTransferServer) {
        self.connection = connection
        self.server = server
    }

    func start() {
        connection.start(queue: .global(qos: .userInitiated))
        read()
    }

    private func read() {
        guard !isClosed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            Task { @MainActor in
                guard let self, !self.isClosed else { return }
                if let content { self.buffer.append(content) }
                if error != nil || isComplete {
                    self.close()
                    return
                }
                self.consume()
                self.read()
            }
        }
    }

    private func consume() {
        guard server != nil else { close(); return }
        if request == nil {
            guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return }
            let headerData = buffer.prefix(headerEnd.lowerBound)
            buffer.removeSubrange(..<headerEnd.upperBound)

            guard let parsed = LANHTTPRequest.parse(headerData) else {
                LANHTTPResponder(connection: connection).sendStatus(400, error: "bad_request")
                close()
                return
            }
            let isPhotoUpload = parsed.method == "POST" && parsed.path == "/photo"
            guard isPhotoUpload || parsed.contentLength <= LANTransferProtocol.maxControlBodyBytes else {
                LANHTTPResponder(connection: connection).sendStatus(413, error: "too_large")
                close()
                return
            }
            request = parsed

            if parsed.method == "POST", parsed.path == "/photo",
               let transferID = parsed.query["t"],
               let index = parsed.query["i"].flatMap(Int.init),
               let fileURL = server?.stagingFileURL(transferID: transferID, index: index) {
                FileManager.default.createDirectories(at: fileURL.deletingLastPathComponent())
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
                bodyFileURL = fileURL
                bodyFileHandle = try? FileHandle(forWritingTo: fileURL)
                if bodyFileHandle == nil {
                    LANHTTPResponder(connection: connection).sendStatus(500, error: "cannot_stage")
                    close()
                    return
                }
            }
        }

        guard let request else { return }
        let remaining = request.contentLength - bodyReceived
        let chunkCount = min(buffer.count, max(0, remaining))
        if chunkCount > 0 {
            let chunk = buffer.prefix(chunkCount)
            if let bodyFileHandle {
                try? bodyFileHandle.write(contentsOf: chunk)
            } else {
                bodyData.append(chunk)
            }
            bodyReceived += chunkCount
            buffer.removeSubrange(..<chunkCount)
        }

        guard bodyReceived >= request.contentLength else { return }
        try? bodyFileHandle?.close()
        bodyFileHandle = nil
        self.request = nil
        isClosed = true

        Task { @MainActor in
            await server?.handle(request, body: bodyData.isEmpty ? nil : bodyData, bodyFileURL: bodyFileURL, from: connection)
            self.onFinish?()
        }
    }

    private func close() {
        isClosed = true
        try? bodyFileHandle?.close()
        bodyFileHandle = nil
        connection.cancel()
        onFinish?()
    }
}

private extension LANHTTPRequest {
    static func parse(_ headerData: Data) -> LANHTTPRequest? {
        guard let text = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first?.split(separator: " "), requestLine.count >= 2 else { return nil }

        let method = String(requestLine[0])
        guard let components = URLComponents(string: String(requestLine[1])),
              let path = components.path as String? else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value { query[item.name] = value }
        }

        var contentLength = 0
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            if parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? -1
                break
            }
        }
        guard contentLength >= 0 else { return nil }
        return LANHTTPRequest(method: method, path: path, query: query, contentLength: contentLength)
    }
}

/// 发送短小 HTTP/1.1 JSON 响应并关闭连接。
@MainActor
private struct LANHTTPResponder {
    let connection: NWConnection

    func sendJSON(_ value: some Encodable, status: Int) {
        let data = try? JSONEncoder().encode(value)
        send(status: status, body: data)
    }

    func sendStatus(_ status: Int, error: String?) {
        sendJSON(LANStatusResponse(ok: status == 200, error: error), status: status)
    }

    private func send(status: Int, body: Data?) {
        let reason = HTTPURLResponse.localizedString(forStatusCode: status)
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: application/json; charset=utf-8\r\n"
        header += "Content-Length: \(body?.count ?? 0)\r\n"
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        if let body { payload.append(body) }
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

private extension FileManager {
    func createDirectories(at url: URL) {
        try? createDirectory(at: url, withIntermediateDirectories: true)
    }
}
