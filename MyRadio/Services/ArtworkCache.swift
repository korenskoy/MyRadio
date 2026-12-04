import AppKit
import CryptoKit
import ImageIO

actor ArtworkCache {
    static let shared = ArtworkCache()

    private let diskDir: URL
    private let ttl: TimeInterval = 30 * 86400
    private let negativeTTL: TimeInterval = 300
    private let maxBytes = 4 * 1024 * 1024
    private let maxPixelSize = 512

    private let memoryCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 250
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    private var activeDownloads: [String: Task<NSImage?, Never>] = [:]
    private var failedAt: [String: Date] = [:]
    private var clearEpoch = 0

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDir = caches.appendingPathComponent("MyRadio/artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    func image(for stationUUID: String, faviconURL: String?) async -> NSImage? {
        let cacheKey = stationUUID as NSString
        if let img = memoryCache.object(forKey: cacheKey) {
            return img
        }

        let fileURL = diskFileURL(for: stationUUID)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let modDate = attrs[.modificationDate] as? Date,
               Date().timeIntervalSince(modDate) < ttl,
               let data = try? Data(contentsOf: fileURL),
               let img = Self.decodeImage(from: data, maxPixelSize: maxPixelSize) {
                storeInMemory(img, forKey: cacheKey)
                return img
            }
            try? FileManager.default.removeItem(at: fileURL)
        }

        guard let faviconURL,
              !faviconURL.isEmpty,
              let url = URL(string: faviconURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              !(url.host?.isEmpty ?? true) else {
            return nil
        }

        if let failed = failedAt[stationUUID], Date().timeIntervalSince(failed) < negativeTTL {
            return nil
        }

        if let existing = activeDownloads[stationUUID] {
            return await existing.value
        }

        let epoch = clearEpoch
        let dest = fileURL
        let maxBytes = self.maxBytes
        let maxPixelSize = self.maxPixelSize
        let session = self.session

        let task = Task<NSImage?, Never> {
            do {
                let (data, response) = try await NetworkActivityLog.shared.tracked(url, session: session)
                guard !Task.isCancelled else { return nil }
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      data.count > 100,
                      data.count <= maxBytes,
                      let img = Self.decodeImage(from: data, maxPixelSize: maxPixelSize) else {
                    return nil
                }
                if !Task.isCancelled {
                    try? data.write(to: dest, options: .atomic)
                }
                return img
            } catch {
                return nil
            }
        }
        activeDownloads[stationUUID] = task
        let result = await task.value

        // If clearAll() ran while this download was suspended, don't clobber a
        // newer post-clear task or repopulate the wiped cache.
        guard clearEpoch == epoch else { return nil }
        activeDownloads[stationUUID] = nil
        if let result {
            failedAt.removeValue(forKey: stationUUID)
            storeInMemory(result, forKey: cacheKey)
        } else {
            failedAt[stationUUID] = Date()
            if failedAt.count > 1000 {
                let cutoff = Date().addingTimeInterval(-negativeTTL)
                failedAt = failedAt.filter { $0.value > cutoff }
            }
        }
        return result
    }

    func clearMemory() {
        memoryCache.removeAllObjects()
    }

    func clearAll() {
        clearEpoch += 1
        memoryCache.removeAllObjects()
        failedAt.removeAll()
        activeDownloads.values.forEach { $0.cancel() }
        activeDownloads.removeAll()
        try? FileManager.default.removeItem(at: diskDir)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    func diskUsage() -> UInt64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: diskDir,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return urls.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + UInt64(size)
        }
    }

    // MARK: - Helpers

    /// Hashes `stationUUID` so untrusted API strings can never traverse paths.
    private func diskFileURL(for stationUUID: String) -> URL {
        let digest = SHA256.hash(data: Data(stationUUID.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent(hex)
    }

    private func storeInMemory(_ img: NSImage, forKey key: NSString) {
        let cost = max(1, Int(img.size.width * img.size.height * 4))
        memoryCache.setObject(img, forKey: key, cost: cost)
    }

    private nonisolated static func decodeImage(from data: Data, maxPixelSize: Int) -> NSImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
        }
        return NSImage(data: data)
    }
}
