import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

#if os(iOS)
/// 封装系统照片选择器：无需申请相册权限即可批量选取照片与视频，并复制为本地临时文件。
struct SystemPhotosPicker: UIViewControllerRepresentable {
    let onCompletion: (Result<[URL], Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.selectionLimit = 0
        configuration.filter = nil
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onCompletion: (Result<[URL], Error>) -> Void

        init(onCompletion: @escaping (Result<[URL], Error>) -> Void) {
            self.onCompletion = onCompletion
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                onCompletion(.success([]))
                return
            }
            Task {
                do {
                    let urls = try await loadFiles(from: results)
                    await MainActor.run { onCompletion(.success(urls)) }
                } catch {
                    await MainActor.run { onCompletion(.failure(error)) }
                }
            }
        }

        /// 将所选项目逐一落盘到临时目录，并尽量保留原始文件名与扩展名。
        private func loadFiles(from results: [PHPickerResult]) async throws -> [URL] {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PersonPhotosPicker", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            var urls: [URL] = []
            for result in results {
                let provider = result.itemProvider
                guard let type = provider.registeredTypeIdentifiers
                    .compactMap({ UTType($0) })
                    .first(where: { $0.conforms(to: .image) || $0.conforms(to: .movie) || $0.conforms(to: .video) }) else {
                    continue
                }

                let sourceURL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                    provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else if let url {
                            continuation.resume(returning: url)
                        } else {
                            continuation.resume(
                                throwing: NSError(domain: "PersonPhotos", code: 1, userInfo: [
                                    NSLocalizedDescriptionKey: "Missing file representation"
                                ])
                            )
                        }
                    }
                }

                let hasAccess = sourceURL.startAccessingSecurityScopedResource()
                defer { if hasAccess { sourceURL.stopAccessingSecurityScopedResource() } }

                let ext = type.preferredFilenameExtension
                    ?? (sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension)
                let baseName = provider.suggestedName
                    .map { ($0 as NSString).deletingPathExtension }
                    ?? UUID().uuidString
                let destination = directory.appendingPathComponent("\(UUID().uuidString)-\(baseName).\(ext)")
                try FileManager.default.copyItem(at: sourceURL, to: destination)
                urls.append(destination)
            }
            return urls
        }
    }
}
#endif
