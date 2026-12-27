import SwiftUI
import AVKit
import ImageIO

#if os(macOS)
import AppKit
/// 当前平台可用的图片类型：macOS 用 NSImage，iOS 用 UIImage。
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

/// 从图片 EXIF 或视频元数据中提取拍摄/创建时间，用于分组、排序与时间筛选。
func extractCapturedAt(from url: URL, isVideo: Bool) -> Date? {
    if isVideo {
        let asset = AVURLAsset(url: url)
        let semaphore = DispatchSemaphore(value: 0)
        var result: Date?
        Task.detached {
            if let item = try? await asset.load(.creationDate) {
                result = try? await item.load(.dateValue)
            }
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 2) == .success {
            if let result { return result }
        }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date)
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return extractEXIFDate(from: source)
}

/// 从内存图片数据中提取 EXIF 拍摄时间。
func extractCapturedAt(from data: Data) -> Date? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return extractEXIFDate(from: source)
}

private func extractEXIFDate(from source: CGImageSource) -> Date? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
        return nil
    }
    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    for value in [
        exif[kCGImagePropertyExifDateTimeOriginal],
        exif[kCGImagePropertyExifDateTimeDigitized],
        tiff[kCGImagePropertyTIFFDateTime]
    ] {
        if let string = value as? String, let date = formatter.date(from: string) { return date }
    }
    return nil
}

/// 根据文件头识别真实媒体扩展名，避免文件名与实际数据不一致。
func detectedMediaExtension(_ data: Data) -> String? {
    if data.count >= 3, data[0] == 0xFF, data[1] == 0xD8, data[2] == 0xFF { return "jpg" }
    if data.count >= 8, data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }
    if data.count >= 4, data.prefix(4) == Data("GIF8".utf8) { return "gif" }
    if data.count >= 12, data[4..<8] == Data("ftyp".utf8) {
        let brand = String(data: data[8..<12], encoding: .ascii) ?? ""
        if brand.hasPrefix("heic") || brand.hasPrefix("heix") || brand.hasPrefix("hevc")
            || brand.hasPrefix("mif1") || brand.hasPrefix("msf1") {
            return "heic"
        }
        if brand.hasPrefix("qt  ") || brand.hasPrefix("isom") || brand.hasPrefix("mp42")
            || brand.hasPrefix("M4V ") || brand.hasPrefix("avc1") {
            return "mov"
        }
    }
    if data.count >= 12, data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WEBP".utf8) {
        return "webp"
    }
    return nil
}

/// 读取磁盘图片，屏蔽 NSImage / UIImage 的 API 差异，并在系统解码失败时回退到 ImageIO。
func loadPlatformImage(from url: URL) -> PlatformImage? {
#if os(macOS)
    if let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0,
       !image.representations.isEmpty {
        return image
    }
    guard let data = try? Data(contentsOf: url),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
#else
    if let image = UIImage(contentsOfFile: url.path) { return image }
    guard let data = try? Data(contentsOf: url),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    return UIImage(cgImage: cgImage)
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

#if os(macOS)
/// 将指定本地图片设为所有显示器的桌面壁纸。
@MainActor
func applyDesktopWallpaper(url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    for screen in NSScreen.screens {
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
    }
}
#endif

/// 打开照片库目录：macOS 在访达中打开；iOS 沙盒目录无法直接打开，改为复制路径。
@MainActor
func revealLibraryDirectory(_ url: URL) {
#if os(macOS)
    NSWorkspace.shared.open(url)
#else
    UIPasteboard.general.string = url.path
#endif
}
