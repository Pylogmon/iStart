import Darwin
import Foundation

nonisolated protocol ApplicationScanning: Sendable {
    var applicationDirectoryBookmarkData: [Data] { get set }
    func scan() -> [InstalledApplication]
}

nonisolated struct ApplicationScanner: ApplicationScanning {
    var searchRoots: [URL] = ApplicationScanner.defaultSearchRoots
    var applicationDirectoryBookmarkData: [Data] = []

    func scan() -> [InstalledApplication] {
        scan(bypassMetadataCache: false)
    }

    func scan(bypassMetadataCache: Bool) -> [InstalledApplication] {
        if bypassMetadataCache {
            ApplicationMetadataCache.shared.removeAll()
        }

        let authorizedRoots = authorizedSearchRoots()
        defer {
            authorizedRoots.forEach { $0.stopAccessing() }
        }

        // Collect unique candidate application URLs in deterministic root order.
        var candidateURLs: [URL] = []
        candidateURLs.reserveCapacity(128)
        var seenResolvedPaths: Set<String> = []
        seenResolvedPaths.reserveCapacity(128)

        for root in uniqueSearchRoots(searchRoots + authorizedRoots.map(\.url)) where fileExists(atPath: root.path) {
            for url in applicationURLs(in: root) {
                let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard seenResolvedPaths.insert(resolvedPath).inserted else { continue }
                candidateURLs.append(url)
            }
        }

        // Parse application bundles concurrently when scanning multiple apps.
        let parsedApplications = parseApplications(from: candidateURLs)

        var appsByID: [String: InstalledApplication] = [:]
        appsByID.reserveCapacity(parsedApplications.count)
        for application in parsedApplications {
            if appsByID[application.id] == nil {
                appsByID[application.id] = application
            }
        }

        return appsByID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func invalidateMetadataCache() {
        ApplicationMetadataCache.shared.removeAll()
    }

    private func parseApplications(from urls: [URL]) -> [InstalledApplication] {
        let count = urls.count
        guard count > 0 else { return [] }

        let languageKey = Locale.preferredLanguages.first ?? ""

        if count < 8 {
            return urls.compactMap { makeApplication(from: $0, languageKey: languageKey) }
        }

        var results = Array<InstalledApplication?>(repeating: nil, count: count)
        results.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let baseAddress = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: count) { index in
                baseAddress[index] = makeApplication(from: urls[index], languageKey: languageKey)
            }
        }

        return results.compactMap { $0 }
    }

    private func applicationURLs(in root: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey]
        var seenPaths: Set<String> = []
        var appURLs: [URL] = []
        var subdirectoriesToEnumerate: [URL] = []

        func appendIfAppDirectory(_ url: URL) {
            guard isDirectoryFollowingSymlinks(atPath: url.path) else { return }
            let path = url.standardizedFileURL.path
            guard seenPaths.insert(path).inserted else { return }
            appURLs.append(url)
        }

        // Single top-level pass captures hidden top-level .app symlinks (e.g., Safari)
        // and identifies non-hidden non-.app subdirectories for recursive enumeration.
        if let topLevelURLs = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: keys,
            options: []
        ) {
            for url in topLevelURLs {
                if isAppExtension(url) {
                    appendIfAppDirectory(url)
                } else {
                    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isHiddenKey])
                    if values?.isHidden != true, values?.isDirectory == true {
                        subdirectoriesToEnumerate.append(url)
                    }
                }
            }
        }

        for subdirectory in subdirectoriesToEnumerate {
            guard let enumerator = FileManager.default.enumerator(
                at: subdirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            for case let url as URL in enumerator where isAppExtension(url) {
                appendIfAppDirectory(url)
                enumerator.skipDescendants()
            }
        }

        return appURLs
    }

    private func makeApplication(from url: URL, languageKey: String) -> InstalledApplication? {
        let appPath = url.path
        let infoPlistPath = appPath + "/Contents/Info.plist"
        let signature = BundleFileSignature(
            path: appPath,
            languageKey: languageKey,
            appModTime: fileModificationTimestamp(atPath: appPath),
            infoPlistModTime: fileModificationTimestamp(atPath: infoPlistPath)
        )

        if let cached = ApplicationMetadataCache.shared.application(for: signature) {
            return cached
        }

        let info = AppInfoReader.infoDictionary(atPath: infoPlistPath)
        let localizedInfo = AppInfoReader.localizedInfoDictionary(forAppPath: appPath)
        let bundleIdentifier = info["CFBundleIdentifier"] as? String
        let categoryIdentifier = info["LSApplicationCategoryType"] as? String
        let name = AppNameResolver.displayName(for: url, info: info, localizedInfo: localizedInfo)
        let id = bundleIdentifier ?? appPath

        let application = InstalledApplication(
            id: id,
            name: name,
            bundleIdentifier: bundleIdentifier,
            categoryIdentifier: categoryIdentifier,
            path: appPath,
            searchKeys: ApplicationSearchIndex.keys(name: name, bundleIdentifier: bundleIdentifier)
        )

        ApplicationMetadataCache.shared.store(application, for: signature)
        return application
    }

    private func isAppExtension(_ url: URL) -> Bool {
        url.pathExtension.caseInsensitiveCompare("app") == .orderedSame
    }

    private func isDirectoryFollowingSymlinks(atPath path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR
    }

    private func fileExists(atPath path: String) -> Bool {
        access(path, F_OK) == 0
    }

    private func uniqueSearchRoots(_ roots: [URL]) -> [URL] {
        var seenPaths: Set<String> = []
        return roots.filter { root in
            let path = root.standardizedFileURL.path
            return seenPaths.insert(path).inserted
        }
    }

    private func authorizedSearchRoots() -> [AuthorizedSearchRoot] {
        applicationDirectoryBookmarkData.compactMap { bookmarkData in
            guard let url = ApplicationDirectoryBookmark.resolve(bookmarkData)?.url else { return nil }

            return AuthorizedSearchRoot(url: url, didStartAccessing: url.startAccessingSecurityScopedResource())
        }
    }

    private static var realHomeDirectory: URL {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else {
            return FileManager.default.homeDirectoryForCurrentUser
        }

        return URL(fileURLWithFileSystemRepresentation: home, isDirectory: true, relativeTo: nil)
    }

    private static var defaultSearchRoots: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            realHomeDirectory.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications", isDirectory: true)
        ] + FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask)
    }
}

private nonisolated struct FileTimestamp: Equatable, Hashable, Sendable {
    let seconds: Int
    let nanoseconds: Int
}

private nonisolated func fileModificationTimestamp(atPath path: String) -> FileTimestamp? {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return FileTimestamp(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
}

private nonisolated struct BundleFileSignature: Equatable, Sendable {
    let path: String
    let languageKey: String
    let appModTime: FileTimestamp?
    let infoPlistModTime: FileTimestamp?
}

/// Thread-safe in-memory metadata cache keyed by bundle path and modification timestamps.
private nonisolated final class ApplicationMetadataCache: @unchecked Sendable {
    static let shared = ApplicationMetadataCache()

    private struct Entry {
        let signature: BundleFileSignature
        let application: InstalledApplication
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func application(for signature: BundleFileSignature) -> InstalledApplication? {
        lock.withLock {
            guard let entry = entries[signature.path], entry.signature == signature else {
                return nil
            }
            return entry.application
        }
    }

    func store(_ application: InstalledApplication, for signature: BundleFileSignature) {
        lock.withLock {
            entries[signature.path] = Entry(signature: signature, application: application)
        }
    }

    func removeAll() {
        lock.withLock {
            entries.removeAll()
        }
    }
}

private nonisolated struct AuthorizedSearchRoot {
    let url: URL
    let didStartAccessing: Bool

    func stopAccessing() {
        if didStartAccessing {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

private enum AppInfoReader {
    nonisolated static func infoDictionary(atPath infoPlistPath: String) -> [String: Any] {
        plistDictionary(atPath: infoPlistPath) ?? [:]
    }

    nonisolated static func localizedInfoDictionary(forAppPath appPath: String) -> [String: String] {
        let resourcesPath = appPath + "/Contents/Resources"
        let localizations = lprojNames(inDirectory: resourcesPath)
        guard !localizations.isEmpty else { return [:] }

        for localization in Bundle.preferredLocalizations(from: localizations) {
            let stringsPath = "\(resourcesPath)/\(localization).lproj/InfoPlist.strings"
            if let strings = plistDictionary(atPath: stringsPath) as? [String: String] {
                return strings
            }
        }

        return [:]
    }

    /// Reads only `.lproj` entry names via POSIX `opendir`/`readdir`, avoiding URL/NSString allocations
    /// for thousands of unrelated resource files inside large app bundles.
    nonisolated private static func lprojNames(inDirectory path: String) -> [String] {
        guard let dir = opendir(path) else { return [] }
        defer { closedir(dir) }

        var localizations: [String] = []
        while let entry = readdir(dir) {
            let nameLength = Int(entry.pointee.d_namlen)
            guard nameLength > 6 else { continue } // ".lproj" is 6 bytes

            let name: String? = withUnsafePointer(to: &entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: nameLength + 1) { cStr in
                    // Check suffix ".lproj" directly on C bytes before allocating Swift String.
                    let suffix = cStr.advanced(by: nameLength - 6)
                    guard suffix[0] == 46, // '.'
                          suffix[1] == 108, // 'l'
                          suffix[2] == 112, // 'p'
                          suffix[3] == 114, // 'r'
                          suffix[4] == 111, // 'o'
                          suffix[5] == 106  // 'j'
                    else {
                        return nil
                    }
                    return String(
                        decoding: UnsafeRawBufferPointer(start: cStr, count: nameLength - 6),
                        as: UTF8.self
                    )
                }
            }

            if let name {
                localizations.append(name)
            }
        }

        return localizations
    }

    nonisolated private static func plistDictionary(atPath path: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        else {
            return nil
        }

        return plist as? [String: Any]
    }
}

private enum AppNameResolver {
    nonisolated static func displayName(
        for url: URL,
        info: [String: Any],
        localizedInfo: [String: String]
    ) -> String {
        func cleaned(_ candidate: String?) -> String? {
            guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty
            else {
                return nil
            }
            let stripped = stripApplicationExtension(trimmed)
            return stripped.isEmpty ? nil : stripped
        }

        func fileSystemName(_ name: String?) -> String? {
            // Launch Services can append another .app to bundles using .APP or .App.
            if let name, name.caseInsensitiveCompare(url.lastPathComponent + ".app") == .orderedSame {
                return String(name.dropLast(4))
            }
            return name
        }

        // Lazy short-circuit evaluation: avoid LaunchServices/filesystem IPC when Info.plist already provides a name.
        if let name = cleaned(localizedInfo["CFBundleDisplayName"]) { return name }
        if let name = cleaned(info["CrAppModeShortcutName"] as? String) { return name }
        if let name = cleaned(localizedInfo["CFBundleName"]) { return name }
        if let name = cleaned(fileSystemName(try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName)) { return name }
        if let name = cleaned(fileSystemName(FileManager.default.displayName(atPath: url.path))) { return name }
        if let name = cleaned(info["CFBundleDisplayName"] as? String) { return name }
        if let name = cleaned(info["CFBundleName"] as? String) { return name }

        return stripApplicationExtension(url.deletingPathExtension().lastPathComponent)
    }

    nonisolated private static func stripApplicationExtension(_ name: String) -> String {
        name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
