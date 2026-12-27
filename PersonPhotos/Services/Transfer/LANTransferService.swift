import Foundation
import Network
#if os(iOS)
import UIKit
#endif

/// 管理局域网设备发现、照片发送与接收的完整流程。
@MainActor
final class LANTransferService: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: "lanTransferEnabled")
            if isEnabled { start() } else { stop() }
        }
    }
    @Published private(set) var peers: [LANPeer] = []
    @Published private(set) var isRefreshingPeers = false
    @Published var incomingTransfer: LANIncomingTransfer?
    @Published private(set) var receiptProgress: LANTransferProgress?
    @Published private(set) var sendProgress: LANTransferProgress?
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    let deviceInfo: LANDeviceInfo

    private let library: PhotoLibrary
    private let client = LANTransferClient()
    private lazy var server = LANTransferServer(deviceInfo: deviceInfo, delegate: self)
    private var browser: NWBrowser?
    private let defaults = UserDefaults.standard
    private var isRunning = false
    private var cancelSendRequested = false
    private var refreshTask: Task<Void, Never>?

    init(library: PhotoLibrary) {
        self.library = library
        self.deviceInfo = Self.makeDeviceInfo()
        self.isEnabled = defaults.object(forKey: "lanTransferEnabled") as? Bool ?? true
    }

    /// 启动局域网服务与附近设备浏览。
    func start() {
        guard isEnabled, !isRunning else { return }
        isRunning = true
        server.start()
        startBrowser()
    }

    /// 停止局域网服务与设备浏览，并终止未完成的任务。
    func stop() {
        isRunning = false
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshingPeers = false
        browser?.cancel()
        browser = nil
        server.stop()
        peers.removeAll()
        incomingTransfer?.decide?(nil)
        incomingTransfer?.decide = nil
        incomingTransfer = nil
        receiptProgress = nil
        cancelSendRequested = true
        client.cancelActiveRequest()
        sendProgress = nil
    }

    /// 重新搜索局域网内的设备，至少展示 1 秒搜索状态以给出明确反馈。
    func refreshPeers() {
        guard isEnabled else { return }
        refreshTask?.cancel()
        isRefreshingPeers = true
        peers.removeAll()
        startBrowser()
        refreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            isRefreshingPeers = false
        }
    }

    private func startBrowser() {
        browser?.cancel()
        let newBrowser = NWBrowser(
            for: .bonjour(
                type: LANTransferProtocol.serviceType,
                domain: LANTransferProtocol.serviceDomain
            ),
            using: .tcp
        )
        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.updatePeers(from: results) }
        }
        newBrowser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                if case .failed(let error) = state {
                    self.reportDiscoveryError(error)
                }
            }
        }
        newBrowser.start(queue: .main)
        browser = newBrowser
    }

    /// 过滤本机服务以及 Bonjour 为同一台设备附加的重名后缀。
    private func isSelfServiceName(_ name: String) -> Bool {
        guard name == deviceInfo.name || name.hasPrefix(deviceInfo.name + " (") else { return false }
        return name == deviceInfo.name || name.hasSuffix(")")
    }

    private func updatePeers(from results: Set<NWBrowser.Result>) {
        var discovered: [String: LANPeer] = [:]
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint,
                  !isSelfServiceName(name) else { continue }
            discovered[name] = LANPeer(id: name, name: name, endpoint: result.endpoint)
        }
        peers = discovered.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// 接受传入传输并创建暂存目录。
    func acceptIncoming() {
        guard let incoming = incomingTransfer else { return }
        incomingTransfer = nil
        let decide = incoming.decide
        incoming.decide = nil

        let directory = library.location
            .appendingPathComponent("Incoming", isDirectory: true)
            .appendingPathComponent(incoming.id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            receiptProgress = LANTransferProgress(
                id: incoming.id,
                peerName: incoming.offer.sender.name,
                photoCount: incoming.offer.photos.count,
                completedCount: 0,
                bytes: 0,
                totalBytes: incoming.offer.totalBytes
            )
            decide?(directory)
        } catch {
            decide?(nil)
            errorMessage = AppLocalization.format("error.lan.directory", error.localizedDescription)
        }
    }

    /// 拒绝传入传输并通知发送方。
    func rejectIncoming() {
        let decide = incomingTransfer?.decide
        incomingTransfer?.decide = nil
        incomingTransfer = nil
        decide?(nil)
    }

    /// 取消正在进行的发送。
    func cancelSend() {
        cancelSendRequested = true
        client.cancelActiveRequest()
    }

    /// 向指定设备发送选中的照片。
    func send(photos: [PhotoItem], to peer: LANPeer) {
        guard sendProgress == nil, !photos.isEmpty else { return }

        let fileManager = FileManager.default
        var validPairs: [(PhotoItem, LANPhotoDescriptor)] = []
        for photo in photos {
            let url = library.fileURL(for: photo)
            let size = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0 else {
                errorMessage = AppLocalization.format("error.lan.missingFile", photo.originalFileName)
                return
            }
            validPairs.append((photo, LANPhotoDescriptor(originalFileName: photo.originalFileName, byteCount: size)))
        }

        let transferID = UUID().uuidString
        let offer = LANTransferOffer(
            transferID: transferID,
            sender: deviceInfo,
            photos: validPairs.map(\.1)
        )
        cancelSendRequested = false

        Task { @MainActor in
            do {
                let remoteInfo = try await client.deviceInfo(from: peer)
                guard remoteInfo.id != deviceInfo.id else { throw LANTransferError.unreachable }

                let response = try await client.sendOffer(offer, to: peer)
                guard response.accepted else { throw LANTransferError.rejected(response.reason) }

                var sentBytes = 0
                for (index, pair) in validPairs.enumerated() {
                    if cancelSendRequested { throw LANTransferError.canceled }
                    let data = try Data(contentsOf: library.fileURL(for: pair.0), options: .mappedIfSafe)
                    try await client.uploadPhoto(
                        data,
                        transferID: transferID,
                        index: index,
                        to: peer
                    )
                    sentBytes += pair.1.byteCount
                    sendProgress = LANTransferProgress(
                        id: transferID,
                        peerName: peer.name,
                        photoCount: validPairs.count,
                        completedCount: index + 1,
                        bytes: sentBytes,
                        totalBytes: offer.totalBytes
                    )
                }
                try await client.completeTransfer(transferID: transferID, to: peer)
                sendProgress = nil
                statusMessage = AppLocalization.format("transfer.sent", validPairs.count, peer.name)
            } catch {
                await client.cancelTransfer(transferID: transferID, to: peer)
                sendProgress = nil
                if case LANTransferError.canceled = error {
                    statusMessage = AppLocalization.text("transfer.sendCanceled")
                } else {
                    errorMessage = AppLocalization.format(
                        "error.lan.send",
                        peer.name,
                        LANTransferError.underlying(error).localizedDescription
                    )
                }
            }
        }
    }

    private static func makeDeviceInfo() -> LANDeviceInfo {
        let defaults = UserDefaults.standard
        let id: String
        if let stored = defaults.string(forKey: "lanDeviceID") {
            id = stored
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: "lanDeviceID")
        }
        #if os(macOS)
        let name = Host.current().localizedName ?? "Mac"
        #else
        let name = UIDevice.current.name
        #endif
        return LANDeviceInfo(id: id, name: name)
    }

    fileprivate func reportDiscoveryError(_ error: Error) {
        errorMessage = AppLocalization.format("error.lan.discovery", (error as NSError).code)
    }
}

// MARK: - LANTransferServerDelegate

extension LANTransferService: LANTransferServerDelegate {
    func transferServer(
        _ server: LANTransferServer,
        didReceive offer: LANTransferOffer,
        from peer: LANPeer
    ) async -> URL? {
        guard incomingTransfer == nil, receiptProgress == nil, sendProgress == nil else { return nil }
        return await withCheckedContinuation { continuation in
            let transfer = LANIncomingTransfer(offer: offer, peer: peer) { directory in
                continuation.resume(returning: directory)
            }
            incomingTransfer = transfer
        }
    }

    func transferServer(
        _ server: LANTransferServer,
        didReceivePhoto descriptor: LANPhotoDescriptor,
        transferID: String,
        receivedBytes: Int
    ) {
        guard var progress = receiptProgress, progress.id == transferID else { return }
        progress = LANTransferProgress(
            id: transferID,
            peerName: progress.peerName,
            photoCount: progress.photoCount,
            completedCount: min(progress.photoCount, progress.completedCount + 1),
            bytes: receivedBytes,
            totalBytes: progress.totalBytes
        )
        receiptProgress = progress
    }

    func transferServer(
        _ server: LANTransferServer,
        didFinishTransfer transferID: String,
        descriptors: [LANPhotoDescriptor]
    ) -> Bool {
        guard let progress = receiptProgress, progress.id == transferID else { return false }
        let directory = library.location
            .appendingPathComponent("Incoming", isDirectory: true)
            .appendingPathComponent(transferID, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let staged: [(URL, String)] = descriptors.enumerated().compactMap { index, descriptor in
            let fileURL = directory.appendingPathComponent("\(index).photo", isDirectory: false)
            return FileManager.default.fileExists(atPath: fileURL.path)
                ? (fileURL, descriptor.originalFileName)
                : nil
        }
        guard staged.count == descriptors.count else { return false }

        let imported = library.importStagedPhotos(staged)
        receiptProgress = nil
        if imported == descriptors.count {
            statusMessage = AppLocalization.format("transfer.received", imported, progress.peerName)
        }
        return imported == descriptors.count
    }

    func transferServer(_ server: LANTransferServer, didCancelTransfer transferID: String) {
        if receiptProgress?.id == transferID {
            receiptProgress = nil
            statusMessage = AppLocalization.text("transfer.receiveCanceled")
        }
    }
}

