import SwiftUI
import AVKit

/// 全屏相簿演示：面向客户逐张挑片，支持收藏、删除与备注。
struct AlbumPresentationView: View {
    let photos: [PhotoItem]
    let onExit: () -> Void

    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var settings: AppSettings
    @State private var sessionSelectedIDs: Set<PhotoItem.ID> = []
    @State private var currentIndex = 0
    @State private var isEditingNote = false
    @State private var noteDraft = ""
    @State private var photoToDelete: PhotoItem?
    #if os(macOS)
    @State private var keyMonitor: Any?
    #endif

    private var currentPhoto: PhotoItem? {
        guard photos.indices.contains(currentIndex) else { return photos.first }
        return photos[currentIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let photo = currentPhoto {
                photoStage(photo)
            } else {
                ContentUnavailableView {
                    Label(settings.text("presentation.empty"), systemImage: "photo.stack")
                }
                .colorScheme(.dark)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    if value.translation.width < -40 {
                        move(1)
                    } else if value.translation.width > 40 {
                        move(-1)
                    }
                }
        )
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { bottomBar }
        .overlay(alignment: .leading) { sideArrow(direction: -1) }
        .overlay(alignment: .trailing) { sideArrow(direction: 1) }
        .sheet(isPresented: $isEditingNote) { noteEditor }
        .alert(item: $photoToDelete) { photo in
            Alert(
                title: Text(settings.text("presentation.delete.title")),
                message: Text(settings.text("presentation.delete.message")),
                primaryButton: .destructive(Text(settings.text("action.delete"))) {
                    deletePhoto(id: photo.id)
                },
                secondaryButton: .cancel(Text(settings.text("action.cancel")))
            )
        }
        #if os(macOS)
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
        #endif
    }

    @ViewBuilder
    private func photoStage(_ photo: PhotoItem) -> some View {
        Group {
            if photo.isVideo {
                PresentationVideoView(url: library.fileURL(for: photo))
            } else if let image = loadPlatformImage(from: library.fileURL(for: photo)) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let note = photo.note, !note.isEmpty {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 96)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: photo.id)
    }

    private var topBar: some View {
        HStack {
            Button(settings.text("presentation.exit"), action: onExit)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            Spacer()

            if !photos.isEmpty {
                Text(settings.format("presentation.progress", min(currentIndex + 1, photos.count), photos.count))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
            }

            Spacer()

            Text(settings.format("presentation.selected", sessionSelectedIDs.count))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 20)
        #if os(macOS)
        .padding(.top, 34)
        .padding(.leading, 72)
        #else
        .padding(.top, 14)
        #endif
        .padding(.bottom, 14)
        .background(LinearGradient(
            colors: [Color.black.opacity(0.65), Color.black.opacity(0)],
            startPoint: .top,
            endPoint: .bottom
        ))
    }

    private var bottomBar: some View {
        HStack(spacing: 20) {
            Button { move(-1) } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(currentIndex <= 0)

            if let photo = currentPhoto {
                Button {
                    photoToDelete = photo
                } label: {
                    Label(settings.text("action.delete"), systemImage: "trash")
                        .foregroundStyle(Color.red)
                }

                Button {
                    library.toggleFavorite(for: photo)
                    let isFavorite = library.photos.first(where: { $0.id == photo.id })?.isFavorite ?? false
                    if isFavorite {
                        sessionSelectedIDs.insert(photo.id)
                    } else {
                        sessionSelectedIDs.remove(photo.id)
                    }
                } label: {
                    Label(
                        settings.text(photo.isFavorite ? "action.unfavorite" : "action.favorite"),
                        systemImage: photo.isFavorite ? "heart.fill" : "heart"
                    )
                    .foregroundStyle(photo.isFavorite ? Color.pink : Color.white)
                }

                Button {
                    noteDraft = photo.note ?? ""
                    isEditingNote = true
                } label: {
                    Label(settings.text("presentation.note"), systemImage: "note.text")
                }
            }

            Button { move(1) } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(photos.isEmpty || currentIndex >= photos.count - 1)
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 24)
    }

    private var noteEditor: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(settings.text("presentation.note"))
                .font(.headline)
            TextField(settings.text("presentation.notePlaceholder"), text: $noteDraft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
            HStack {
                Spacer()
                Button(settings.text("action.cancel")) { isEditingNote = false }
                Button(settings.text("action.save")) {
                    if let photo = currentPhoto {
                        library.setNote(noteDraft, forPhotoID: photo.id)
                    }
                    isEditingNote = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 340)
    }

    private func canMove(_ direction: Int) -> Bool {
        direction < 0 ? currentIndex > 0 : currentIndex < photos.count - 1
    }

    private func sideArrow(direction: Int) -> some View {
        Button { move(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .opacity(canMove(direction) ? 1 : 0.2)
        .disabled(!canMove(direction))
        .padding(.horizontal, 16)
    }

    private func move(_ delta: Int) {
        guard !photos.isEmpty else { return }
        currentIndex = min(max(currentIndex + delta, 0), photos.count - 1)
    }

    private func deletePhoto(id: PhotoItem.ID) {
        library.deletePhotos(withIDs: [id])
        sessionSelectedIDs.remove(id)
        photoToDelete = nil
        // photos 由上层按资源库实时计算，删除后会少一张，避免索引越界。
        currentIndex = min(currentIndex, max(0, photos.count - 2))
    }

    #if os(macOS)
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 123 { move(-1); return nil }
            if event.keyCode == 124 { move(1); return nil }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
    #endif
}

private struct PresentationVideoView: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { player = AVPlayer(url: url) }
            .onDisappear {
                player?.pause()
                player = nil
            }
    }
}
