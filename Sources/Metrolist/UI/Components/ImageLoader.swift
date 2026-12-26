import AppKit
import CryptoKit
import SwiftUI

/// Loads artwork with a memory cache backed by a persistent disk cache, so covers for
/// downloaded music remain visible offline.
actor ImageLoader {
    static let shared = ImageLoader()

    private nonisolated(unsafe) let memory = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        memory.countLimit = 600
        // Bytes of decoded picture: a few large covers count for as much as many small ones.
        memory.totalCostLimit = 96 * 1024 * 1024
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
    }

    private nonisolated func diskURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return AppPaths.artwork.appendingPathComponent(digest)
    }

    /// The name a picture is kept under. YouTube's covers are asked for in the size needed, which
    /// is part of the address; other pictures (covers in the listener's own files, video
    /// thumbnails) come in one size and are kept once per size shown.
    private nonisolated static func key(_ url: String, _ pixels: Int?) -> String {
        guard let pixels, !url.contains("googleusercontent.com"), !url.contains("ggpht.com") else { return url }
        return "\(url)#\(pixels)"
    }

    /// `pixels`: the shorter side of the space the picture fills; nil for the picture as it is.
    nonisolated func cachedImage(for url: String, pixels: Int? = nil) -> NSImage? {
        memory.object(forKey: Self.key(url, pixels) as NSString)
    }

    /// Brings a picture much larger than it will be shown down to size.
    private nonisolated static func fit(_ data: Data, pixels: Int?) -> NSImage? {
        guard let pixels, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              min(width, height) > pixels * 3 / 2
        else { return NSImage(data: data) }
        let longest = (Double(pixels) * Double(max(width, height)) / Double(min(width, height))).rounded(.up)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int(longest),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return NSImage(data: data) }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private nonisolated static func bytes(_ image: NSImage) -> Int {
        image.representations.map { $0.pixelsWide * $0.pixelsHigh * 4 }.max() ?? 0
    }

    func image(for url: String, pixels: Int? = nil) async -> NSImage? {
        let key = Self.key(url, pixels)
        if let cached = memory.object(forKey: key as NSString) { return cached }
        if let task = inFlight[key] { return await task.value }
        let task = Task<NSImage?, Never> { [session] in
            // Local Music covers are files already on this Mac (never copied into the cache).
            if url.hasPrefix("file://"), let local = URL(string: url) { return (try? Data(contentsOf: local)).flatMap { Self.fit($0, pixels: pixels) } }
            let file = diskURL(for: url)
            if let data = try? Data(contentsOf: file), let image = Self.fit(data, pixels: pixels) { return image }
            guard let remote = URL(string: url),
                  let (data, response) = try? await session.data(from: remote),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = Self.fit(data, pixels: pixels)
            else { return nil }
            try? data.write(to: file, options: .atomic)
            return image
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { memory.setObject(image, forKey: key as NSString, cost: Self.bytes(image)) }
        return image
    }
}

/// Square (or circular) artwork with a placeholder while loading.
struct ArtworkView: View {
    let url: String?
    var size: CGFloat
    var cornerRadius: CGFloat = 6
    var circular = false
    /// Pixel size requested from the image CDN; defaults to twice the point size.
    var pixelSize: Int?

    @ViewState private var image: NSImage?

    private var pixels: Int { pixelSize ?? Int(min(size, 600) * 2) }

    private var resolvedURL: String? { url?.resizedThumbnail(pixels) }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                Image(systemName: circular ? "person.fill" : "music.note")
                    .font(.system(size: size * 0.32))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        .task(id: resolvedURL) {
            guard let resolvedURL else {
                image = nil
                return
            }
            if let cached = ImageLoader.shared.cachedImage(for: resolvedURL, pixels: pixels) {
                image = cached
                return
            }
            image = await ImageLoader.shared.image(for: resolvedURL, pixels: pixels)
        }
    }
}
