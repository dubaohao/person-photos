import SwiftUI

/// 局域网传输中心：展示本机状态、传输进度与附近设备。
struct LANTransferView: View {
    @EnvironmentObject private var transfer: LANTransferService
    @EnvironmentObject private var settings: AppSettings

    /// 构建卡片式传输状态页面。
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                deviceCard

                sectionHeader(settings.text("transfer.progress.title"))
                progressCard

                HStack(alignment: .firstTextBaseline) {
                    sectionHeader(settings.text("transfer.nearbyDevices"))
                    Button {
                        transfer.refreshPeers()
                    } label: {
                        HStack(spacing: 6) {
                            if transfer.isRefreshingPeers {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(settings.text("action.refresh"))
                        }
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!transfer.isEnabled || transfer.isRefreshingPeers)
                }

                if transfer.peers.isEmpty {
                    emptyDevicesCard
                } else {
                    VStack(spacing: 10) {
                        ForEach(transfer.peers) { peer in
                            deviceRow(peer)
                        }
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.appWindowBackground)
        .navigationTitle(settings.text("transfer.title"))
    }

    /// 本机名称、可见状态与开关。
    private var deviceCard: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 5) {
                Text(settings.text("transfer.thisDevice"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(transfer.deviceInfo.name)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle()
                        .fill(transfer.isEnabled ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(settings.text(transfer.isEnabled ? "transfer.status.online" : "transfer.status.offline"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            Toggle(settings.text("transfer.enable"), isOn: $transfer.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(18)
        .background(cardBackground)
    }

    /// 当前发送或接收进度；空闲时显示最近状态提示。
    @ViewBuilder
    private var progressCard: some View {
        if let progress = transfer.sendProgress {
            activeProgressCard(progress, isSending: true)
        } else if let progress = transfer.receiptProgress {
            activeProgressCard(progress, isSending: false)
        } else {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.10))
                        .frame(width: 40, height: 40)
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(transfer.statusMessage ?? settings.text("transfer.progress.idle"))
                        .font(.subheadline.weight(.medium))
                    Text(settings.text("transfer.description"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(cardBackground)
        }
    }

    private func activeProgressCard(_ progress: LANTransferProgress, isSending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: isSending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.format(
                        isSending ? "transfer.sending" : "transfer.receiving",
                        progress.peerName,
                        progress.completedCount,
                        progress.photoCount
                    ))
                    .font(.subheadline.weight(.semibold))
                    Text("\(LANTransferFormat.bytes(progress.bytes)) / \(LANTransferFormat.bytes(progress.totalBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Text("\(Int(progress.fraction * 100))%")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)

                if isSending {
                    Button(settings.text("action.cancel")) { transfer.cancelSend() }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            ProgressView(value: progress.fraction)
                .tint(Color.accentColor)
        }
        .padding(16)
        .background(cardBackground)
    }

    /// 附近没有设备时的空状态卡片。
    private var emptyDevicesCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.10))
                    .frame(width: 56, height: 56)
                if transfer.isRefreshingPeers {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Color.accentColor)
                } else {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.accentColor)
                }
            }
            Text(settings.text(transfer.isRefreshingPeers ? "transfer.searching" : "transfer.noPeers"))
                .font(.headline)
            if !transfer.isRefreshingPeers {
                Button(settings.text("action.refresh")) { transfer.refreshPeers() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!transfer.isEnabled)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(cardBackground)
    }

    /// 已发现设备的状态卡片。
    private func deviceRow(_ peer: LANPeer) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.accentColor.opacity(0.12))
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(peer.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Label(settings.text("transfer.status.online"), systemImage: "network")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(settings.text("transfer.device.status"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.appWindowBackground))
        }
        .padding(14)
        .background(cardBackground)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(Color.appControlBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}

/// 收到其他设备传输请求时的确认弹窗。
struct LANIncomingTransferSheet: View {
    @EnvironmentObject private var transfer: LANTransferService
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 76, height: 76)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            Text(settings.text("transfer.incoming.title"))
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)

            if let incoming = transfer.incomingTransfer {
                Text(settings.format(
                    "transfer.incoming.message",
                    incoming.offer.sender.name,
                    incoming.offer.photos.count,
                    LANTransferFormat.bytes(incoming.offer.totalBytes)
                ))
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Label(settings.format("photos.count", incoming.offer.photos.count), systemImage: "photo.stack")
                    Label(LANTransferFormat.bytes(incoming.offer.totalBytes), systemImage: "internaldrive")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.appControlBackground))
            }

            HStack(spacing: 12) {
                Button(role: .cancel) {
                    transfer.rejectIncoming()
                } label: {
                    Text(settings.text("transfer.reject"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    transfer.acceptIncoming()
                } label: {
                    Text(settings.text("transfer.accept"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.top, 6)
        }
        .padding(28)
        .minFrameForDesktop(minWidth: 420, minHeight: 320)
    }
}

/// 悬浮的传输进度条，在相册页发送时立即反馈。
struct LANProgressBanner: View {
    let progress: LANTransferProgress
    let isSending: Bool
    let cancelAction: (() -> Void)?

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: isSending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.format(
                        isSending ? "transfer.sending" : "transfer.receiving",
                        progress.peerName,
                        progress.completedCount,
                        progress.photoCount
                    ))
                    .font(.subheadline.weight(.semibold))
                    Text("\(LANTransferFormat.bytes(progress.bytes)) / \(LANTransferFormat.bytes(progress.totalBytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Text("\(Int(progress.fraction * 100))%")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)

                if let cancelAction {
                    Button(settings.text("action.cancel")) { cancelAction() }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            ProgressView(value: progress.fraction)
                .tint(Color.accentColor)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .frame(maxWidth: 500)
    }
}

/// 局域网传输中的体积格式化辅助。
private enum LANTransferFormat {
    static func bytes(_ value: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }
}

#Preview {
    LANTransferView()
        .environmentObject(LANTransferService(library: PhotoLibrary()))
        .environmentObject(AppSettings())
}
