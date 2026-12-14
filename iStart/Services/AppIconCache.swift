import AppKit
import Darwin
import Foundation

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()

    private let cache = NSCache<NSString, AppIconCacheEntry>()
    private let validationInterval: TimeInterval
    private let uptime: () -> TimeInterval
    private let loadIcon: (String) -> NSImage
    private let backgroundLoadIcon: (@Sendable (String) -> NSImage)?
    private var inFlightLoads: [NSString: Task<NSImage, Never>] = [:]
    private var prewarmTask: Task<Void, Never>?

    init(
        validationInterval: TimeInterval = 30,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        loadIcon: ((String) -> NSImage)? = nil
    ) {
        self.validationInterval = validationInterval
        self.uptime = uptime
        if let loadIcon {
            self.loadIcon = loadIcon
            self.backgroundLoadIcon = nil
        } else {
            let workspaceLoader: @Sendable (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }
            self.loadIcon = workspaceLoader
            self.backgroundLoadIcon = workspaceLoader
        }
        cache.countLimit = 512
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    /// Synchronous icon accessor returning an isolated copy (preserves caller-safe mutation contract).
    func icon(forFile path: String, size: CGFloat) -> NSImage {
        let key = cacheKey(path: path, size: size)
        let now = uptime()

        if let entry = cache.object(forKey: key) {
            // Hovering, typing, and selection changes must not stat every visible app.
            if now - entry.lastValidation < validationInterval {
                return entry.imageCopy()
            }
            if Self.iconVersion(forAppPath: path, iconResourcePath: entry.iconResourcePath) == entry.version {
                entry.lastValidation = now
                return entry.imageCopy()
            }
        }

        let scale = Self.currentBackingScaleFactor()
        let loaded = Self.loadAndRasterize(path: path, size: size, scale: scale, loadIcon: loadIcon)
        let entry = AppIconCacheEntry(
            image: loaded.image,
            iconResourcePath: loaded.iconResourcePath,
            version: loaded.version,
            lastValidation: now
        )
        cache.setObject(entry, forKey: key, cost: loaded.cost)

        return entry.imageCopy()
    }

    /// Fast, zero-copy, zero-I/O cache lookup for read-only SwiftUI rendering.
    /// Returns nil on cache miss or when revalidation is needed so the caller can load off-main.
    func cachedDisplayIcon(forFile path: String, size: CGFloat) -> NSImage? {
        let key = cacheKey(path: path, size: size)
        guard let entry = cache.object(forKey: key) else { return nil }
        if uptime() - entry.lastValidation < validationInterval {
            return entry.image
        }
        return nil
    }

    /// Non-blocking icon loader for SwiftUI views. Coalesces duplicate requests for the same path & size.
    func loadDisplayIcon(forFile path: String, size: CGFloat) async -> NSImage {
        let key = cacheKey(path: path, size: size)
        let now = uptime()

        if let entry = cache.object(forKey: key), now - entry.lastValidation < validationInterval {
            return entry.image
        }

        if let existingTask = inFlightLoads[key] {
            return await existingTask.value
        }

        guard let loader = self.backgroundLoadIcon else {
            return icon(forFile: path, size: size)
        }

        let existingEntry = cache.object(forKey: key)
        let scale = Self.currentBackingScaleFactor()

        let task = Task<NSImage, Never> {
            let result = await Task.detached(priority: .userInitiated) { () -> LoadedIconResult? in
                if let existingEntry,
                   AppIconCache.iconVersion(forAppPath: path, iconResourcePath: existingEntry.iconResourcePath) == existingEntry.version {
                    return nil
                }
                return AppIconCache.loadAndRasterize(path: path, size: size, scale: scale, loadIcon: loader)
            }.value

            let finishedAt = self.uptime()
            self.inFlightLoads.removeValue(forKey: key)

            if let result {
                let entry = AppIconCacheEntry(
                    image: result.image,
                    iconResourcePath: result.iconResourcePath,
                    version: result.version,
                    lastValidation: finishedAt
                )
                self.cache.setObject(entry, forKey: key, cost: result.cost)
                return entry.image
            } else if let existingEntry {
                existingEntry.lastValidation = finishedAt
                return existingEntry.image
            } else {
                return self.icon(forFile: path, size: size)
            }
        }

        inFlightLoads[key] = task
        return await task.value
    }

    /// Warms the cache asynchronously on a utility queue so visible tiles render immediately on frame 0.
    func prewarm(paths: [String], size: CGFloat) {
        let uniquePaths = Array(NSOrderedSet(array: paths).compactMap { $0 as? String })
        guard !uniquePaths.isEmpty else { return }

        let now = uptime()
        let missingPaths = uniquePaths.filter { path in
            let key = cacheKey(path: path, size: size)
            guard let entry = cache.object(forKey: key) else { return true }
            return now - entry.lastValidation >= validationInterval
        }
        guard !missingPaths.isEmpty else { return }

        guard let loader = self.backgroundLoadIcon else { return }

        prewarmTask?.cancel()
        let scale = Self.currentBackingScaleFactor()

        prewarmTask = Task(priority: .utility) { [weak self] in
            for path in missingPaths {
                guard !Task.isCancelled else { return }
                let loaded = await Task.detached(priority: .utility) {
                    AppIconCache.loadAndRasterize(path: path, size: size, scale: scale, loadIcon: loader)
                }.value
                guard !Task.isCancelled, let self else { return }

                let key = self.cacheKey(path: path, size: size)
                let entry = AppIconCacheEntry(
                    image: loaded.image,
                    iconResourcePath: loaded.iconResourcePath,
                    version: loaded.version,
                    lastValidation: self.uptime()
                )
                self.cache.setObject(entry, forKey: key, cost: loaded.cost)
            }
        }
    }

    func removeAllIcons() {
        prewarmTask?.cancel()
        prewarmTask = nil
        inFlightLoads.values.forEach { $0.cancel() }
        inFlightLoads.removeAll()
        cache.removeAllObjects()
    }

    private func cacheKey(path: String, size: CGFloat) -> NSString {
        "\(path)|\(size)" as NSString
    }

    private static func currentBackingScaleFactor() -> CGFloat {
        let maxScale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2.0
        return max(maxScale, 1.0)
    }

    nonisolated private static func loadAndRasterize(
        path: String,
        size: CGFloat,
        scale: CGFloat,
        loadIcon: (String) -> NSImage
    ) -> LoadedIconResult {
        let iconResourcePath = iconResourcePath(forAppPath: path)
        let version = iconVersion(forAppPath: path, iconResourcePath: iconResourcePath)
        let rawImage = loadIcon(path)
        let targetSize = NSSize(width: size, height: size)

        let preparedImage: NSImage
        let cost: Int

        if rawImage.representations.isEmpty {
            // Preserve exact behavior for synthetic/test NSImages without bitmap representations.
            let copy = rawImage.copy() as? NSImage ?? NSImage(size: targetSize)
            copy.size = targetSize
            preparedImage = copy
            cost = max(Int(ceil(size * scale) * ceil(size * scale) * 4), 1024)
        } else {
            let pixelSize = max(Int(ceil(size * scale)), 1)
            if let rasterized = rasterize(rawImage, targetSize: targetSize, pixelSize: pixelSize) {
                preparedImage = rasterized
                cost = pixelSize * pixelSize * 4
            } else {
                let copy = rawImage.copy() as? NSImage ?? NSImage(size: targetSize)
                copy.size = targetSize
                preparedImage = copy
                cost = pixelSize * pixelSize * 4
            }
        }

        return LoadedIconResult(
            image: preparedImage,
            iconResourcePath: iconResourcePath,
            version: version,
            cost: cost
        )
    }

    /// Downsamples multi-representation `.icns` images (often 1024x1024 / 4MB) into a compact Retina CGImage.
    nonisolated private static func rasterize(
        _ source: NSImage,
        targetSize: NSSize,
        pixelSize: Int
    ) -> NSImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        let drawRect = NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        var proposedRect = drawRect
        if let cgImage = source.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
            context.draw(cgImage, in: drawRect)
        } else {
            let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            source.draw(in: drawRect, from: .zero, operation: .copy, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
        }

        guard let outputCGImage = context.makeImage() else { return nil }
        return NSImage(cgImage: outputCGImage, size: targetSize)
    }

    nonisolated private static func iconVersion(forAppPath appPath: String, iconResourcePath: String?) -> AppIconVersion {
        let infoPlistPath = appPath + "/Contents/Info.plist"
        return AppIconVersion(
            appModificationTime: modificationTimestamp(atPath: appPath),
            infoPlistModificationTime: modificationTimestamp(atPath: infoPlistPath),
            iconResourceModificationTime: iconResourcePath.flatMap(modificationTimestamp(atPath:))
        )
    }

    nonisolated private static func modificationTimestamp(atPath path: String) -> IconTimestamp? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return IconTimestamp(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
    }

    nonisolated private static func iconResourcePath(forAppPath appPath: String) -> String? {
        let infoPlistPath = appPath + "/Contents/Info.plist"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: infoPlistPath), options: .mappedIfSafe),
              let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let iconFileName = iconFileName(in: info)
        else {
            return nil
        }

        let resourcesPath = appPath + "/Contents/Resources"
        let hasExtension = (iconFileName as NSString).pathExtension.isEmpty == false
        let candidateNames = hasExtension ? [iconFileName] : [iconFileName, "\(iconFileName).icns"]

        for name in candidateNames {
            let candidatePath = "\(resourcesPath)/\(name)"
            if access(candidatePath, F_OK) == 0 {
                return candidatePath
            }
        }

        return nil
    }

    nonisolated private static func iconFileName(in info: [String: Any]) -> String? {
        if let iconFile = info["CFBundleIconFile"] as? String {
            return iconFile
        }

        guard let primaryIcon = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any],
              let iconFiles = primaryIcon["CFBundleIconFiles"] as? [String],
              let iconFile = iconFiles.last
        else {
            return nil
        }

        return iconFile
    }
}

private nonisolated struct LoadedIconResult: @unchecked Sendable {
    let image: NSImage
    let iconResourcePath: String?
    let version: AppIconVersion
    let cost: Int
}

private nonisolated final class AppIconCacheEntry: @unchecked Sendable {
    let image: NSImage
    let iconResourcePath: String?
    let version: AppIconVersion
    var lastValidation: TimeInterval

    init(image: NSImage, iconResourcePath: String?, version: AppIconVersion, lastValidation: TimeInterval) {
        self.image = image
        self.iconResourcePath = iconResourcePath
        self.version = version
        self.lastValidation = lastValidation
    }

    func imageCopy() -> NSImage {
        image.copy() as? NSImage ?? image
    }
}

private nonisolated struct IconTimestamp: Equatable, Sendable {
    let seconds: Int
    let nanoseconds: Int
}

private nonisolated struct AppIconVersion: Equatable, Sendable {
    var appModificationTime: IconTimestamp?
    var infoPlistModificationTime: IconTimestamp?
    var iconResourceModificationTime: IconTimestamp?
}
