import AppKit
import ImageIO
import Synchronization
import WaveCore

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
    /// The full address of a cover on the person's server. It holds the login, so it's made only when it's needed.
    var server: (@Sendable (_ id: String, _ pixels: Int) -> URL)? { get { address.withLock { $0 } } set { address.withLock { $0 = newValue } } }
    private let address = Mutex<(@Sendable (String, Int) -> URL)?>(nil)
    private let session: URLSession, serverSession = MusicServer.session(), disk: URLCache
    private init() {
        let c = URLSessionConfiguration.default
        disk = URLCache(memoryCapacity: 1 << 20, diskCapacity: 300 << 20); c.urlCache = disk; c.requestCachePolicy = .returnCacheDataElseLoad; c.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: c); memory.totalCostLimit = 64 << 20
    }
    private func key(_ url: URL, _ size: Size) -> NSString { "\(size.rawValue) \(url.absoluteString)" as NSString }
    func ready(_ url: URL, _ size: Size) -> CGImage? { memory.object(forKey: key(url, size)) }

    func load(_ url: URL, _ size: Size) async -> CGImage? {
        if let hit = ready(url, size) { return hit }
        if let id = ServerCover.id(url) {
            guard let data = await fromServer(id, size.file), let image = await Self.decode(data, size.rawValue) else { return nil }
            memory.setObject(image, forKey: key(url, size), cost: image.bytesPerRow * image.height); return image
        }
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
    /// Kept on disk under a made-up address, because the real one has the login in it.
    private func fromServer(_ id: String, _ pixels: Int) async -> Data? {
        var c = URLComponents(string: "https://cover.invalid/")!; c.queryItems = [.init(name: "id", value: id), .init(name: "size", value: "\(pixels)")]
        let name = URLRequest(url: c.url!)
        if let hit = disk.cachedResponse(for: name) { return hit.data }
        guard let u = server?(id, pixels), let (data, r) = try? await serverSession.data(from: u), let h = r as? HTTPURLResponse, h.statusCode == 200, h.mimeType?.hasPrefix("image/") == true else { return nil }
        if h.value(forHTTPHeaderField: "Cache-Control")?.contains("no-store") != true, let keep = HTTPURLResponse(url: c.url!, statusCode: 200, httpVersion: nil, headerFields: ["Cache-Control": "max-age=31536000"]) { disk.storeCachedResponse(CachedURLResponse(response: keep, data: data), for: name) }
        return data
    }
    @concurrent private static func decode(_ data: Data, _ pixels: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                             kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
    }
}
