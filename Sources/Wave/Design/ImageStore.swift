import AppKit
import ImageIO

/// Covers, shrunk to the size they're shown at and kept in memory. Files are cached on disk by the system.
final class ImageStore: Sendable {
    static let shared = ImageStore()
    /// How many pixels are kept in memory.
    enum Size: Int, Sendable { case small = 128, card = 448, big = 640, large = 1280
        /// The closest size Tidal has.
        var file: Int { switch self { case .small: 160; case .card, .big: 640; case .large: 1280 } }
    }
    /// Megabytes of covers to keep.
    var limit: Int { get { memory.totalCostLimit >> 20 } set { memory.totalCostLimit = newValue << 20 } }
    func empty() { memory.removeAllObjects() }
    private nonisolated(unsafe) let memory = NSCache<NSString, CGImage>() // NSCache is thread-safe.
    private let session: URLSession
    private init() {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 300 << 20); c.requestCachePolicy = .returnCacheDataElseLoad; c.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: c); memory.totalCostLimit = 64 << 20
    }
    private func key(_ url: URL, _ size: Size) -> NSString { "\(size.rawValue) \(url.absoluteString)" as NSString }
    func ready(_ url: URL, _ size: Size) -> CGImage? { memory.object(forKey: key(url, size)) }

    func load(_ url: URL, _ size: Size) async -> CGImage? {
        if let hit = ready(url, size) { return hit }
        // Tidal keeps each cover in several sizes. Fall back to the original if this one doesn't exist.
        let sized = URL(string: url.absoluteString.replacing(/\/\d+x\d+\.jpg$/, with: "/\(size.file)x\(size.file).jpg")) ?? url
        for u in sized == url ? [url] : [sized, url] {
            guard let (data, r) = try? await session.data(from: u) else { if Task.isCancelled { return nil }; continue }
            guard (r as? HTTPURLResponse)?.statusCode ?? 200 == 200, let image = await Self.decode(data, size.rawValue) else { continue }
            memory.setObject(image, forKey: key(url, size), cost: image.bytesPerRow * image.height)
            return image
        }
        return nil
    }
    @concurrent private static func decode(_ data: Data, _ pixels: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                             kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
    }
}
