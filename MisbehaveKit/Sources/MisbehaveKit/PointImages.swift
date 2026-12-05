import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The photos attached to points, as files in the App Group container next to the JSON files:
/// `images/<event id>.jpg` (what was sent) and `images/<event id>-thumb.jpg` (for the history).
///
/// A photo never changes after it was given, so app and notification extension may both write
/// the same file: they write the same bytes, atomically. Only the app deletes.
public struct PointImages: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static let shared = PointImages(directory: LocalStore.shared.directory.appendingPathComponent("images", isDirectory: true))

    /// Long edge of a sent photo, in pixels.
    public static let maxPixelSize = 1440
    /// Long edge of the thumbnail in the history, in pixels.
    public static let thumbnailPixelSize = 640
    public static let quality = 0.6

    public func url(for id: String) -> URL {
        directory.appendingPathComponent("\(Self.safe(id)).jpg")
    }

    public func thumbnailURL(for id: String) -> URL {
        directory.appendingPathComponent("\(Self.safe(id))-thumb.jpg")
    }

    public func exists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: id).path)
    }

    /// Stores a photo that is already compressed (`compress`) and makes its thumbnail.
    public func save(_ data: Data, for id: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(data, to: url(for: id))
        if let thumbnail = Self.compress(data, maxPixelSize: Self.thumbnailPixelSize) {
            try? write(thumbnail, to: thumbnailURL(for: id))
        }
    }

    /// Copies a photo CloudKit downloaded. Its file is only valid for a moment, so this has to happen right away.
    @discardableResult
    public func saveDownloaded(_ fileURL: URL, for id: String) -> Bool {
        guard !exists(id), let data = try? Data(contentsOf: fileURL) else { return exists(id) }
        return (try? save(data, for: id)) != nil
    }

    public func delete(_ id: String) {
        try? FileManager.default.removeItem(at: url(for: id))
        try? FileManager.default.removeItem(at: thumbnailURL(for: id))
    }

    /// Removes photos of points that no longer exist. Files younger than `grace` stay: the
    /// notification extension may have just written one for a point the app has not merged yet.
    public func prune(keeping ids: Set<String>, grace: TimeInterval = 3600) {
        let keep = Set(ids.map(Self.safe))
        let cutoff = Date.now.addingTimeInterval(-grace)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            let id = name.hasSuffix("-thumb") ? String(name.dropLast("-thumb".count)) : name
            guard !keep.contains(id) else { continue }
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < cutoff { try? FileManager.default.removeItem(at: file) }
        }
    }

    public func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Scales any image the photo library hands over down to `maxPixelSize` on its long edge and
    /// encodes it as JPEG, upright. A photo ends up at about 150–450 KB.
    public static func compress(_ data: Data, maxPixelSize: Int = maxPixelSize, quality: Double = quality) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// Event ids are UUIDs or CloudKit record names; never let one reach outside the folder.
    private static func safe(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}
