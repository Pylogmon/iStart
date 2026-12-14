import AppKit
import Defaults
import Foundation
import Testing
@testable import iStart

@MainActor
struct OptimizationVerificationTests {
    @Test func incrementalSearchMatchesFullScanAcrossTypingAndBackspacing() {
        let model = StartMenuModel(defaults: isolatedDefaults())
        let apps = [
            makeAppModel("keynote", name: "Keynote", bundleID: "com.apple.Keynote"),
            makeAppModel("my-notes", name: "My Notes", bundleID: "com.example.notes-helper"),
            makeAppModel("notes", name: "Notes", bundleID: "com.apple.Notes"),
            makeAppModel("notion", name: "Notion", bundleID: "notion.id"),
            makeAppModel("notepad", name: "Notepad++", bundleID: "com.example.notepad"),
            makeAppModel("safari", name: "Safari", bundleID: "com.apple.Safari"),
            makeAppModel("wechat", name: "微信", bundleID: "com.tencent.xinWeChat")
        ]
        model.applications = apps

        for query in ["n", "no", "not", "note", "notes", "not", "no", "wx", "w", ""] {
            model.searchText = query
            let incremental = model.filteredApplications
            let full = ApplicationSearchMatcher.filter(
                apps,
                normalizedQuery: ApplicationSearchIndex.normalize(query)
            )
            #expect(incremental == full, "Mismatch for query '\(query)'")
        }
    }

    @Test func asciiAndUnicodeNormalizationPreservesExpectedBehavior() {
        #expect(ApplicationSearchIndex.normalize("  Visual   Studio-Code!  ", keepingSpaces: true) == "visual studio code")
        #expect(ApplicationSearchIndex.normalize("  Visual   Studio-Code!  ", keepingSpaces: false) == "visualstudiocode")
        #expect(ApplicationSearchIndex.normalize("Café Pro", keepingSpaces: true) == "cafe pro")
        #expect(ApplicationSearchIndex.normalize("ＶＳＣ", keepingSpaces: false) == "vsc")
        #expect(ApplicationSearchIndex.normalize("   ", keepingSpaces: true).isEmpty)
    }

    @Test func parallelScannerFindsAllBundlesAndRefreshesModifiedInfoPlist() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        for index in 1...20 {
            let padded = String(format: "%02d", index)
            try makeBundle("App\(padded)", bundleIdentifier: "com.example.app\(padded)", in: root)
        }

        let scanner = ApplicationScanner(searchRoots: [root])
        let firstScan = scanner.scan(bypassMetadataCache: true)
        #expect(firstScan.count == 20)
        #expect(firstScan.first?.name == "App01")
        #expect(firstScan.last?.name == "App20")

        // Second scan reuses metadata cache and returns identical results.
        let cachedScan = scanner.scan()
        #expect(cachedScan == firstScan)

        // Modifying Info.plist mtime + metadata invalidates that single bundle's cache entry.
        let targetInfoURL = root
            .appendingPathComponent("App05.app/Contents/Info.plist")
        let updatedInfo: [String: Any] = [
            "CFBundleIdentifier": "com.example.app05",
            "CrAppModeShortcutName": "Renamed App05",
            "LSApplicationCategoryType": "public.app-category.utilities",
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: updatedInfo, format: .xml, options: 0)
        try data.write(to: targetInfoURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(60)],
            ofItemAtPath: targetInfoURL.path
        )

        let updatedScan = scanner.scan()
        #expect(updatedScan.contains {
            $0.id == "com.example.app05"
                && $0.name == "Renamed App05"
                && $0.categoryIdentifier == "public.app-category.utilities"
        })
    }

    @Test func categoryBuilderGroupsKnownAndUnknownCategoriesDeterministically() {
        let apps = [
            InstalledApplication(id: "z", name: "Zed", bundleIdentifier: "dev.zed", categoryIdentifier: "public.app-category.developer-tools", path: "/Zed.app"),
            InstalledApplication(id: "a", name: "Alpha", bundleIdentifier: "com.a", categoryIdentifier: "public.app-category.developer-tools", path: "/Alpha.app"),
            InstalledApplication(id: "u", name: "Unknown", bundleIdentifier: "com.u", categoryIdentifier: "public.app-category.custom-unknown", path: "/Unknown.app"),
            InstalledApplication(id: "n", name: "NoCategory", bundleIdentifier: "com.n", categoryIdentifier: nil, path: "/NoCategory.app")
        ]

        let categories = ApplicationCategoryBuilder.buildCategories(from: apps)
        #expect(categories.count == 2)

        let devCategory = categories.first { $0.id == "public.app-category.developer-tools" }
        #expect(devCategory?.applications.map(\.name) == ["Alpha", "Zed"])

        let otherCategory = categories.first { $0.id == ApplicationCategory.otherID }
        #expect(otherCategory?.applications.map(\.name) == ["NoCategory", "Unknown"])
    }

    @Test func iconCacheRasterizesLargeBitmapIconsToCompactRetinaSize() async {
        let largeBitmap = makeSolidBitmapImage(pixelSize: 512)
        let cache = AppIconCache(loadIcon: { _ in largeBitmap })

        let icon = cache.icon(forFile: "/fake/Large.app", size: 42)
        #expect(icon.size == NSSize(width: 42, height: 42))

        // Verify rasterized bitmap is compact (downsampled from 512px to 42 * backingScale).
        let maxExpectedPixels = Int(ceil(42 * max(NSScreen.screens.map(\.backingScaleFactor).max() ?? 2.0, 2.0)))
        if let cgImage = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            #expect(cgImage.width <= maxExpectedPixels)
            #expect(cgImage.height <= maxExpectedPixels)
        }

        // Subsequent display icon lookup hits cache immediately without reloading.
        let cached = cache.cachedDisplayIcon(forFile: "/fake/Large.app", size: 42)
        #expect(cached != nil)
        #expect(cached?.size == NSSize(width: 42, height: 42))

        let asyncLoaded = await cache.loadDisplayIcon(forFile: "/fake/Large.app", size: 42)
        #expect(asyncLoaded.size == NSSize(width: 42, height: 42))
    }

    @Test func navigationControllerDispatchesCommandsAndLayeredEscape() {
        let navigation = StartMenuNavigationController()
        var downCount = 0
        var upCount = 0
        var openCount = 0
        var overlayOpen = true

        navigation.onMoveSelectionDown = { downCount += 1 }
        navigation.onMoveSelectionUp = { upCount += 1 }
        navigation.onOpenSelection = { openCount += 1 }
        navigation.onHandleEscape = {
            if overlayOpen {
                overlayOpen = false
                return true
            }
            return false
        }

        navigation.moveSelectionDown()
        navigation.moveSelectionUp()
        navigation.openSelection()

        #expect(downCount == 1)
        #expect(upCount == 1)
        #expect(openCount == 1)
        #expect(navigation.handleEscape() == true)
        #expect(navigation.handleEscape() == false)
    }

    @Test func pinnedSetAndDerivedCollectionsStayInSync() {
        let model = StartMenuModel(defaults: isolatedDefaults())
        let a = makeAppModel("a", name: "Alpha", bundleID: "com.example.a")
        let b = makeAppModel("b", name: "Beta", bundleID: "com.example.b")
        let c = makeAppModel("c", name: "Gamma", bundleID: "com.example.c")
        model.applications = [a, b, c]

        #expect(!model.isPinned(a))
        model.togglePinned(b)
        model.togglePinned(a)
        #expect(model.isPinned(a))
        #expect(model.isPinned(b))
        #expect(!model.isPinned(c))
        #expect(model.pinnedApplications == [b, a])

        model.movePinnedApplication(a, toPositionOf: b)
        #expect(model.pinnedApplications == [a, b])

        model.togglePinned(a)
        #expect(!model.isPinned(a))
        #expect(model.pinnedApplications == [b])
    }

    private func makeAppModel(_ id: String, name: String, bundleID: String) -> InstalledApplication {
        InstalledApplication(
            id: id,
            name: name,
            bundleIdentifier: bundleID,
            path: "/\(name).app",
            searchKeys: ApplicationSearchIndex.keys(name: name, bundleIdentifier: bundleID)
        )
    }

    private func makeSolidBitmapImage(pixelSize: Int) -> NSImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        let cgImage = context.makeImage()!
        return NSImage(cgImage: cgImage, size: NSSize(width: pixelSize, height: pixelSize))
    }

    private func makeBundle(_ name: String, bundleIdentifier: String, in root: URL) throws {
        let appURL = root.appendingPathComponent("\(name).app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleDisplayName": name,
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("iStartOptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func isolatedDefaults() -> UserDefaults {
        let suiteName = "iStartOptTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}
