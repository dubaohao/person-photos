import SwiftUI
import AVKit

#if os(macOS)
import AppKit
/// 当前平台可用的图片类型：macOS 用 NSImage，iOS 用 UIImage。
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

/// 读取磁盘图片，屏蔽 NSImage / UIImage 的 API 差异。
func loadPlatformImage(from url: URL) -> PlatformImage? {
#if os(macOS)
    NSImage(contentsOf: url)
#else
    UIImage(contentsOfFile: url.path)
#endif
}

private let videoThumbnailCache = NSCache<NSString, PlatformImage>()

/// 读取照片或视频的缩略图，视频首帧会缓存以避免重复解码。
func loadPlatformThumbnail(from url: URL, isVideo: Bool) -> PlatformImage? {
    guard isVideo else { return loadPlatformImage(from: url) }
    let key = url.path as NSString
    if let cached = videoThumbnailCache.object(forKey: key) { return cached }

    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 420, height: 320)
    guard let cgImage = try? generator.copyCGImage(
        at: CMTime(seconds: 0.1, preferredTimescale: 600),
        actualTime: nil
    ) else { return nil }

    #if os(macOS)
    let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    #else
    let image = UIImage(cgImage: cgImage)
    #endif
    videoThumbnailCache.setObject(image, forKey: key)
    return image
}

extension Image {
    /// 用当前平台的图片类型构造 SwiftUI 的 Image。
    init(platformImage: PlatformImage) {
#if os(macOS)
        self.init(nsImage: platformImage)
#else
        self.init(uiImage: platformImage)
#endif
    }
}

extension Color {
    /// 窗口背景色。
    static var appWindowBackground: Color {
#if os(macOS)
        Color(nsColor: .windowBackgroundColor)
#else
        Color(uiColor: .systemBackground)
#endif
    }

    /// 控件背景色，用于照片卡片的占位底色。
    static var appControlBackground: Color {
#if os(macOS)
        Color(nsColor: .controlBackgroundColor)
#else
        Color(uiColor: .secondarySystemBackground)
#endif
    }

    /// 大图预览的画布背景色。
    static var appCanvasBackground: Color {
#if os(macOS)
        Color(nsColor: .underPageBackgroundColor)
#else
        Color(uiColor: .systemGroupedBackground)
#endif
    }
}

extension View {
    /// `.help` 仅在 macOS 生效，iOS 上直接跳过。
    @ViewBuilder
    func helpOnMacOS(_ text: String) -> some View {
#if os(macOS)
        help(text)
#else
        self
#endif
    }

    /// 桌面上设置窗口最小尺寸；iOS 交给系统自行布局。
    @ViewBuilder
    func minFrameForDesktop(minWidth: CGFloat, minHeight: CGFloat) -> some View {
#if os(macOS)
        frame(minWidth: minWidth, minHeight: minHeight)
#else
        self
#endif
    }

    /// `.navigationSubtitle` 仅在 macOS 生效。
    @ViewBuilder
    func navigationSubtitleOnMacOS(_ subtitle: String) -> some View {
#if os(macOS)
        navigationSubtitle(subtitle)
#else
        self
#endif
    }
}

/// 打开照片库目录：macOS 在访达中打开；iOS 沙盒目录无法直接打开，改为复制路径。
@MainActor
func revealLibraryDirectory(_ url: URL) {
#if os(macOS)
    NSWorkspace.shared.open(url)
#else
    UIPasteboard.general.string = url.path
#endif
}
