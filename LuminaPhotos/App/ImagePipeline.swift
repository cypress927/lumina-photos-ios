import CryptoKit
import LuminaCore
import SwiftUI
import UIKit

/// High-performance dual-layer (memory + disk) image pipeline with pure-Swift ThumbHash decoding.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let thumbHashCache = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let session: URLSession
    private let inFlightLock = NSLock()
    private var inFlightTasks: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        memoryCache.countLimit = 800
        memoryCache.totalCostLimit = 180 * 1024 * 1024 // ~180 MB memory budget
        thumbHashCache.countLimit = 2000

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.diskDirectory = caches.appendingPathComponent("LuminaImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.timeoutIntervalForRequest = 20
        cfg.urlCache = nil // Managed explicitly by our disk cache
        self.session = URLSession(configuration: cfg)
    }

    func thumbHashImage(for base64: String?) -> UIImage? {
        guard let base64, !base64.isEmpty else { return nil }
        let key = base64 as NSString
        if let cached = thumbHashCache.object(forKey: key) {
            return cached
        }
        guard let cgImage = ThumbHashDecoder.decodeCGImage(base64: base64) else {
            return nil
        }
        let img = UIImage(cgImage: cgImage)
        thumbHashCache.setObject(img, forKey: key)
        return img
    }

    func cachedImage(for url: URL) -> UIImage? {
        memoryCache.object(forKey: url.absoluteString as NSString)
    }

    func loadImage(from url: URL) async -> UIImage? {
        let memKey = url.absoluteString as NSString
        if let cached = memoryCache.object(forKey: memKey) {
            return cached
        }

        // Deduplicate concurrent requests for the same URL
        inFlightLock.lock()
        if let existing = inFlightTasks[url] {
            inFlightLock.unlock()
            return await existing.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            let diskPath = self.diskFileURL(for: url)

            // 1. Check disk cache
            if let data = try? Data(contentsOf: diskPath),
               let img = UIImage(data: data) {
                self.storeInMemory(img, key: memKey)
                return img
            }

            // 2. Fetch over network (iOS 14+ UIImage natively decodes WebP, JPEG, PNG, HEIC)
            do {
                let (data, response) = try await self.session.data(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    return nil
                }
                guard let img = UIImage(data: data) else {
                    return nil
                }
                try? data.write(to: diskPath, options: .atomic)
                self.storeInMemory(img, key: memKey)
                return img
            } catch {
                return nil
            }
        }

        inFlightTasks[url] = task
        inFlightLock.unlock()

        let result = await task.value

        inFlightLock.lock()
        inFlightTasks.removeValue(forKey: url)
        inFlightLock.unlock()

        return result
    }

    func cacheDiskSizeBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for file in files {
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        thumbHashCache.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    private func storeInMemory(_ image: UIImage, key: NSString) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memoryCache.setObject(image, forKey: key, cost: max(1, cost))
    }

    private func diskFileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(name)
    }
}

/// SwiftUI view that renders ThumbHash immediately and fades in the cached/remote WebP image.
struct LuminaAsyncImage: View {
    let url: URL?
    let thumbHash: String?
    var contentMode: ContentMode = .fill

    @State private var loadedImage: UIImage?
    @State private var placeholder: UIImage?

    var body: some View {
        ZStack {
            if let img = loadedImage {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if let placeholder {
                Image(uiImage: placeholder)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .task(id: url) {
            if let url, let cached = ImagePipeline.shared.cachedImage(for: url) {
                loadedImage = cached
                return
            }
            if placeholder == nil, let thumbHash {
                placeholder = ImagePipeline.shared.thumbHashImage(for: thumbHash)
            }
            guard let url else { return }
            let image = await ImagePipeline.shared.loadImage(from: url)
            if !Task.isCancelled, let image {
                loadedImage = image
            }
        }
    }
}
