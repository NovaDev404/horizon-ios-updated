import Darwin
import ImageIO
import SwiftUI
import UIKit

/// A screenshot the game took (F2, or the touch screenshot button) into `Documents/screenshots`.
struct Shot: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    private let device: dev_t
    private let inode: ino_t
    private let size: off_t
    private let changed: Date
    var id: URL { url }

    /// Newest first, with a stable name order if two dates match.
    static func all(in directory: URL = URL.documentsDirectory.appending(path: "screenshots", directoryHint: .isDirectory)) -> [Shot] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .compactMap { try? snapshot($0) }
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                return lhs.url.lastPathComponent < rhs.url.lastPathComponent
            }
    }

    private static func snapshot(_ url: URL) throws -> Shot {
        var info = stat()
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            guard lstat(path, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return try snapshot(url, info: info)
    }

    private static func snapshot(_ url: URL, info: stat) throws -> Shot {
        guard info.st_size > 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw POSIXError(.EINVAL) }
        func date(_ time: timespec) -> Date {
            Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
        }
        return Shot(url: url, date: date(info.st_mtimespec), device: info.st_dev, inode: info.st_ino,
                    size: info.st_size, changed: date(info.st_ctimespec))
    }

    private func verify(_ file: FileHandle) throws {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard try Self.snapshot(url, info: info) == self else { throw POSIXError(.EBUSY) }
    }

    private func openVerified() throws -> FileHandle {
        let descriptor = try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            // Open one inode and refuse links or pipes that replaced the listed shot.
            let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return descriptor
        }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try verify(input)
        return input
    }

    /// Decode from the listed file's descriptor. ImageIO can seek through the
    /// compressed bytes without reading or copying the entire PNG up front.
    func decode<T>(_ transform: (CGImageSource) -> T?) -> T? {
        guard size > 0, let file = try? openVerified() else { return nil }
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, offset, length in
                guard let info else { return 0 }
                let file = Unmanaged<FileHandle>.fromOpaque(info).takeUnretainedValue()
                var count: Int
                repeat {
                    count = pread(file.fileDescriptor, buffer, length, offset)
                } while count < 0 && errno == EINTR
                return max(0, count)
            },
            releaseInfo: { info in
                if let info { Unmanaged<FileHandle>.fromOpaque(info).release() }
            }
        )
        let owner = Unmanaged.passRetained(file)
        guard let provider = CGDataProvider(directInfo: owner.toOpaque(), size: size, callbacks: &callbacks) else {
            owner.release()
            return nil
        }
        guard let source = CGImageSourceCreateWithDataProvider(
            provider, [kCGImageSourceShouldCache: false] as CFDictionary
        ), let result = transform(source), (try? verify(file)) != nil else {
            return nil
        }
        return result
    }

    func fullImage() -> UIImage? {
        decode { source in
            guard let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = metadata[kCGImagePropertyPixelWidth] as? Int,
                  let height = metadata[kCGImagePropertyPixelHeight] as? Int else { return nil }
            // Bound the viewer's image memory.
            if max(width, height) > 4096 {
                let options = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
            }
            guard let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            ) else { return nil }
            let raw = (metadata[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
            let orientation: UIImage.Orientation
            switch CGImagePropertyOrientation(rawValue: raw) {
            case .upMirrored: orientation = .upMirrored
            case .down: orientation = .down
            case .downMirrored: orientation = .downMirrored
            case .leftMirrored: orientation = .leftMirrored
            case .right: orientation = .right
            case .rightMirrored: orientation = .rightMirrored
            case .left: orientation = .left
            default: orientation = .up
            }
            return UIImage(cgImage: image, scale: 1, orientation: orientation)
        }
    }

    func thumbnail(maxPixelSize: Int) -> UIImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        return decode { source in
            CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
        }
    }

    func copyForSharing() throws -> SharedScreenshot {
        let input = try openVerified()
        defer { try? input.close() }

        let manager = FileManager.default
        let snapshot = try SharedScreenshot.stage(name: url.lastPathComponent)
        guard manager.createFile(atPath: snapshot.url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: snapshot.url)
        defer { try? output.close() }
        var remaining = size
        while remaining > 0 {
            try Task.checkCancellation()
            guard let bytes = try input.read(upToCount: Int(min(remaining, 1 << 20))), !bytes.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try output.write(contentsOf: bytes)
            remaining -= off_t(bytes.count)
        }
        try verify(input)
        try output.close()
        return snapshot
    }

    func remove() throws {
        do {
            guard try Self.snapshot(url) == self else { throw POSIXError(.EBUSY) }
        } catch let error as POSIXError where error.code == .ENOENT {
            return
        }
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            // Unlike FileManager.removeItem, unlink cannot recursively delete
            // a directory that replaced this file after the gallery listed it.
            if unlink(path) == 0 { return }
            let code = errno
            if code != ENOENT { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        }
    }
}

final class SharedScreenshot: Identifiable, Sendable {
    private static let stagingRoot: URL = {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("horizon-screenshot-shares", isDirectory: true)
        try? manager.removeItem(at: root)
        return root
    }()

    fileprivate static func stage(name: String) throws -> SharedScreenshot {
        let directory = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return SharedScreenshot(directory: directory, name: name)
    }

    let url: URL
    var id: URL { url }

    private init(directory: URL, name: String) {
        url = directory.appendingPathComponent(name)
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

struct GalleryPanel: View {
    @State private var shots: [Shot] = []
    @State private var opened: Shot?
    @State private var shareSnapshot: SharedScreenshot?
    @State private var busy = false
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 145), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if shots.isEmpty {
                    ContentUnavailableView(
                        "No screenshots yet",
                        systemImage: "camera",
                        description: Text("Screenshots taken in Horizon will appear here.")
                    )
                    .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(shots) { shot in
                            Button {
                                opened = shot
                            } label: {
                                ScreenshotThumbnail(shot: shot)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open screenshot \(shot.url.lastPathComponent)")
                            .contextMenu {
                                Button {
                                    share(shot)
                                } label: {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                                .disabled(busy)
                                Button(role: .destructive) {
                                    remove(shot)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(12)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Gallery")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            }
            .refreshable { reload() }
            .task { reload() }
            .fullScreenCover(item: $opened) { shot in
                ScreenshotViewer(
                    shot: shot,
                    onShare: { share(shot) },
                    onDelete: { remove(shot); opened = nil }
                )
            }
            .sheet(item: $shareSnapshot) { snapshot in
                ActivityView(items: [snapshot.url])
                    .ignoresSafeArea()
            }
            .alert("Gallery", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func reload() {
        Task {
            let latest = await Task.detached(priority: .utility) {
                Shot.all()
            }.value
            shots = latest
        }
    }

    private func share(_ shot: Shot) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let copy = try await Task.detached(priority: .utility) {
                    try shot.copyForSharing()
                }.value
                shareSnapshot = copy
            } catch {
                errorMessage = "Horizon couldn't prepare this screenshot for sharing."
            }
            busy = false
        }
    }

    private func remove(_ shot: Shot) {
        do {
            try shot.remove()
            shots.removeAll { $0 == shot }
        } catch {
            errorMessage = "This screenshot changed or could not be deleted."
            reload()
        }
    }
}

private struct ScreenshotThumbnail: View {
    let shot: Shot
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(Color(uiColor: .secondarySystemGroupedBackground))
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ProgressView()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(shot.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                .padding(6)
        }
        .task {
            guard image == nil else { return }
            image = await Task.detached(priority: .utility) {
                shot.thumbnail(maxPixelSize: 720)
            }.value
        }
    }
}

private struct ScreenshotViewer: View {
    let shot: Shot
    let onShare: () -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var confirmingDelete = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 8)
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                Spacer()
                Text(shot.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                    .font(.caption.monospacedDigit())
                Spacer()
                Button(action: onShare) {
                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                }
                Button { confirmingDelete = true } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44)
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .background(.black.opacity(0.55))
        }
        .confirmationDialog("Delete this screenshot?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive, action: onDelete)
            Button("Cancel", role: .cancel) {}
        }
        .task {
            image = await Task.detached(priority: .userInitiated) {
                shot.fullImage()
            }.value
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

