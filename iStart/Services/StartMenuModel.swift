import AppKit
import Combine
import Defaults
import Foundation

@MainActor
final class StartMenuModel: ObservableObject {
    @Published var applications: [InstalledApplication] = [] {
        didSet {
            rebuildApplicationIndexes()
            invalidateSearchCache()
            rebuildDerivedCollections()
        }
    }
    @Published var pinnedApplicationIDs: [String] {
        didSet {
            pinnedApplicationIDSet = Set(pinnedApplicationIDs)
            rebuildPinnedApplications()
        }
    }
    @Published var recentApplicationIDs: [String] {
        didSet {
            rebuildRecentApplications()
        }
    }
    @Published var searchText = "" {
        didSet {
            if searchText != oldValue {
                updateNormalizedSearchState()
            }
        }
    }
    @Published var launchError: String?
    @Published var hotKey: HotKey {
        didSet {
            defaults[.hotKey] = hotKey
        }
    }
    @Published var showSettingsAtLaunch: Bool {
        didSet {
            defaults[.showSettingsAtLaunch] = showSettingsAtLaunch
        }
    }
    @Published var showsRecommendedSection: Bool {
        didSet {
            defaults[.showsRecommendedSection] = showsRecommendedSection
        }
    }
    @Published var restoresStartMenuState: Bool {
        didSet {
            defaults[.restoresStartMenuState] = restoresStartMenuState
        }
    }
    @Published var dockIconClickBehavior: DockIconClickBehavior {
        didSet {
            defaults[.dockIconClickBehavior] = dockIconClickBehavior
        }
    }
    @Published var defaultAllAppsDisplayMode: AllAppsDisplayMode {
        didSet {
            defaults[.defaultAllAppsDisplayMode] = defaultAllAppsDisplayMode
        }
    }
    @Published private(set) var pinnedApplicationRowCount: Int
    @Published private(set) var recommendedApplicationRowCount: Int
    @Published private(set) var recentApplicationLimit: Int
    @Published private(set) var loginItemStatus: LoginItemStatus
    @Published var loginItemError: String?
    @Published private(set) var applicationSearchDirectories: [URL]
    @Published var hotKeyRegistrationStatus: HotKeyRegistrationStatus = .unknown
    @Published private(set) var searchFocusToken = UUID()
    @Published private(set) var homeResetToken = UUID()
    @Published private(set) var isReloadingApplications = false

    /// Direct callback wired by StartMenuWindowController to dismiss the menu without NotificationCenter broadcast.
    var onRequestHide: (() -> Void)?

    private var scanner: any ApplicationScanning
    private let defaults: UserDefaults
    private let loginItemManager: LoginItemManaging
    private var needsApplicationReload = false
    private var needsForcedReload = false
    private var lastApplicationReload: TimeInterval?

    // O(1) lookup tables and cached derived collections to avoid per-frame allocations during SwiftUI body passes.
    private var applicationsByID: [String: InstalledApplication] = [:]
    private var applicationsByBundleID: [String: InstalledApplication] = [:]
    private var pinnedApplicationIDSet: Set<String> = []
    private var cachedPinnedApplications: [InstalledApplication] = []
    private var cachedRecentApplications: [InstalledApplication] = []
    private(set) var allAppCategories: [ApplicationCategory] = []

    // Incremental search cache: typing additional characters narrows previous matches in O(k) while preserving original order ties.
    private var normalizedSearchQuery = ""
    private var cachedSearchQuery: String?
    private var cachedSearchCandidates: [(originalIndex: Int, application: InstalledApplication)]?
    private var cachedFilteredApplications: [InstalledApplication]?

    private var applicationDirectoryAccess: [ApplicationDirectoryAccess]

    init(
        scanner: any ApplicationScanning = ApplicationScanner(),
        defaults: UserDefaults = .standard,
        loginItemManager: LoginItemManaging = LoginItemService()
    ) {
        var scanner = scanner
        let storedBookmarks = defaults[.applicationSearchDirectoryBookmarks]
        let applicationSearchDirectoryBookmarks = storedBookmarks.map {
            ApplicationDirectoryBookmark.resolve($0)?.bookmarkData ?? $0
        }
        if applicationSearchDirectoryBookmarks != storedBookmarks {
            defaults[.applicationSearchDirectoryBookmarks] = applicationSearchDirectoryBookmarks
        }
        scanner.applicationDirectoryBookmarkData = applicationSearchDirectoryBookmarks
        self.scanner = scanner
        self.defaults = defaults
        self.loginItemManager = loginItemManager

        let storedPinnedIDs = defaults[.pinnedApplicationIDs]
        self.pinnedApplicationIDs = storedPinnedIDs
        self.pinnedApplicationIDSet = Set(storedPinnedIDs)

        let storedRecentLimit = defaults[.recentApplicationLimit]
        let recentApplicationLimit = Defaults.clampedRecentApplicationLimit(storedRecentLimit)
        let storedRecentIDs = defaults[.recentApplicationIDs]
        let trimmedRecentIDs = Array(storedRecentIDs.prefix(recentApplicationLimit))
        self.recentApplicationIDs = trimmedRecentIDs

        self.hotKey = Defaults.loadHotKey(from: defaults)
        self.showsRecommendedSection = defaults[.showsRecommendedSection]
        self.showSettingsAtLaunch = defaults[.showSettingsAtLaunch]
        self.restoresStartMenuState = defaults[.restoresStartMenuState]
        self.dockIconClickBehavior = defaults[.dockIconClickBehavior]
        self.defaultAllAppsDisplayMode = defaults[.defaultAllAppsDisplayMode]

        let storedPinnedRows = defaults[.pinnedApplicationRowCount]
        let pinnedApplicationRowCount = Defaults.clampedPinnedApplicationRowCount(storedPinnedRows)
        self.pinnedApplicationRowCount = pinnedApplicationRowCount

        let storedRecommendedRows = defaults[.recommendedApplicationRowCount]
        let recommendedApplicationRowCount = Defaults.clampedRecommendedApplicationRowCount(storedRecommendedRows)
        self.recommendedApplicationRowCount = recommendedApplicationRowCount

        self.recentApplicationLimit = recentApplicationLimit
        self.loginItemStatus = loginItemManager.status

        let directories = Self.applicationSearchDirectoryURLs(from: applicationSearchDirectoryBookmarks)
        self.applicationDirectoryAccess = directories.map(ApplicationDirectoryAccess.init)
        self.applicationSearchDirectories = directories

        // Only write back to UserDefaults when clamping actually altered stored values.
        if storedPinnedRows != pinnedApplicationRowCount {
            defaults[.pinnedApplicationRowCount] = pinnedApplicationRowCount
        }
        if storedRecommendedRows != recommendedApplicationRowCount {
            defaults[.recommendedApplicationRowCount] = recommendedApplicationRowCount
        }
        if storedRecentIDs != trimmedRecentIDs {
            defaults[.recentApplicationIDs] = trimmedRecentIDs
        }
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var filteredApplications: [InstalledApplication] {
        let query = normalizedSearchQuery
        guard !query.isEmpty else { return applications }

        if cachedSearchQuery == query, let cachedFilteredApplications {
            return cachedFilteredApplications
        }

        // Incremental narrowing: if the new query extends the previous query, only re-score prior matches.
        let candidates: [(originalIndex: Int, application: InstalledApplication)]
        if let previousQuery = cachedSearchQuery,
           !previousQuery.isEmpty,
           query.hasPrefix(previousQuery),
           let previousCandidates = cachedSearchCandidates {
            candidates = previousCandidates
        } else {
            candidates = applications.enumerated().map { ($0.offset, $0.element) }
        }

        var scored: [(originalIndex: Int, application: InstalledApplication, score: Int)] = []
        scored.reserveCapacity(min(candidates.count, 32))

        for candidate in candidates {
            if let score = ApplicationSearchMatcher.score(candidate.application, normalizedQuery: query) {
                scored.append((candidate.originalIndex, candidate.application, score))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.originalIndex < rhs.originalIndex
        }

        let results = scored.map(\.application)
        cachedSearchQuery = query
        cachedSearchCandidates = scored.map { ($0.originalIndex, $0.application) }
        cachedFilteredApplications = results
        return results
    }

    var pinnedApplications: [InstalledApplication] {
        cachedPinnedApplications
    }

    var recentApplications: [InstalledApplication] {
        cachedRecentApplications
    }

    var launchesAtLogin: Bool {
        loginItemStatus.isEnabled
    }

    func refreshLoginItemStatus() {
        let currentStatus = loginItemManager.status
        if loginItemStatus != currentStatus {
            loginItemStatus = currentStatus
        }
    }

    func setLaunchesAtLogin(_ launchesAtLogin: Bool) {
        do {
            try loginItemManager.setEnabled(launchesAtLogin)
            loginItemStatus = loginItemManager.status
            loginItemError = nil
        } catch {
            loginItemStatus = loginItemManager.status
            loginItemError = String.localizedStringWithFormat(
                String(localized: "Could not update Open at Login: %@"),
                error.localizedDescription
            )
        }
    }

    func setRecentApplicationLimit(_ limit: Int) {
        let limit = Defaults.clampedRecentApplicationLimit(limit)
        guard recentApplicationLimit != limit else { return }

        recentApplicationLimit = limit
        trimRecentApplications()
        defaults[.recentApplicationLimit] = limit
    }

    func setPinnedApplicationRowCount(_ rowCount: Int) {
        let rowCount = Defaults.clampedPinnedApplicationRowCount(rowCount)
        guard pinnedApplicationRowCount != rowCount else { return }

        pinnedApplicationRowCount = rowCount
        defaults[.pinnedApplicationRowCount] = rowCount
    }

    func setRecommendedApplicationRowCount(_ rowCount: Int) {
        let rowCount = Defaults.clampedRecommendedApplicationRowCount(rowCount)
        guard recommendedApplicationRowCount != rowCount else { return }

        recommendedApplicationRowCount = rowCount
        defaults[.recommendedApplicationRowCount] = rowCount
    }

    func reloadApplications() {
        applyApplications(scanner.scan())
    }

    func addApplicationSearchDirectory() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Add Application Folder")
        panel.message = String(localized: "Choose a folder that contains applications, such as your Applications folder.")
        panel.prompt = String(localized: "Add")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let bookmarkData = try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            var bookmarks = defaults[.applicationSearchDirectoryBookmarks]
            let existingURLs = Self.applicationSearchDirectoryURLs(from: bookmarks)
            guard !existingURLs.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) else { return }

            bookmarks.append(bookmarkData)
            saveApplicationSearchDirectoryBookmarks(bookmarks)
            reloadApplicationsInBackground()
        } catch {
            launchError = String.localizedStringWithFormat(
                String(localized: "Could not add application folder: %@"),
                error.localizedDescription
            )
        }
    }

    func removeApplicationSearchDirectory(_ directory: URL) {
        let keptBookmarks = defaults[.applicationSearchDirectoryBookmarks].filter { bookmarkData in
            guard let url = ApplicationDirectoryBookmark.resolve(bookmarkData)?.url else { return true }

            return url.standardizedFileURL != directory.standardizedFileURL
        }

        saveApplicationSearchDirectoryBookmarks(keptBookmarks)
        reloadApplicationsInBackground()
    }

    func reloadApplicationsInBackground(force: Bool = true) {
        if isReloadingApplications {
            if force {
                needsApplicationReload = true
                needsForcedReload = true
            }
            return
        }

        if !force, let lastApplicationReload,
           ProcessInfo.processInfo.systemUptime - lastApplicationReload < 30 {
            return
        }
        isReloadingApplications = true

        if force {
            ApplicationScanner.invalidateMetadataCache()
        }

        let scanner = scanner
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let applications = scanner.scan()

            DispatchQueue.main.async {
                guard let self else { return }
                self.isReloadingApplications = false
                if self.needsApplicationReload {
                    let shouldForce = self.needsForcedReload
                    self.needsApplicationReload = false
                    self.needsForcedReload = false
                    self.reloadApplicationsInBackground(force: shouldForce)
                } else {
                    if force {
                        AppIconCache.shared.removeAllIcons()
                    }
                    self.applyApplications(applications)
                }
            }
        }
    }

    private func applyApplications(_ applications: [InstalledApplication]) {
        if self.applications != applications {
            self.applications = applications
            prewarmVisibleIcons()
        }
        lastApplicationReload = ProcessInfo.processInfo.systemUptime
    }

    func focusSearch() {
        searchFocusToken = UUID()
    }

    func prepareForPresentation() {
        if !restoresStartMenuState {
            if !searchText.isEmpty {
                searchText = ""
            }
            homeResetToken = UUID()
        }

        focusSearch()
    }

    func launch(_ application: InstalledApplication) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true

        NSWorkspace.shared.openApplication(at: application.url, configuration: configuration) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }

                if let error {
                    self.launchError = "Could not open \(application.name): \(error.localizedDescription)"
                    return
                }

                self.launchError = nil
                self.rememberLaunch(application)
                if let onRequestHide = self.onRequestHide {
                    onRequestHide()
                } else {
                    NotificationCenter.default.post(name: .startMenuShouldHide, object: nil)
                }
            }
        }
    }

    func isPinned(_ application: InstalledApplication) -> Bool {
        pinnedApplicationIDSet.contains(application.id)
    }

    func togglePinned(_ application: InstalledApplication) {
        if let index = pinnedApplicationIDs.firstIndex(of: application.id) {
            pinnedApplicationIDs.remove(at: index)
        } else {
            pinnedApplicationIDs.append(application.id)
        }

        defaults[.pinnedApplicationIDs] = pinnedApplicationIDs
    }

    func resetPinnedApplications() {
        pinnedApplicationIDs.removeAll()
        defaults[.pinnedApplicationIDs] = []
    }

    func movePinnedApplication(_ source: InstalledApplication, toPositionOf destination: InstalledApplication) {
        var orderedIDs = pinnedApplicationIDs
        if orderedIDs.isEmpty {
            orderedIDs = defaultPinnedApplications.map(\.id)
        }

        guard source.id != destination.id,
              let sourceIndex = orderedIDs.firstIndex(of: source.id),
              let destinationIndex = orderedIDs.firstIndex(of: destination.id)
        else { return }

        orderedIDs.remove(at: sourceIndex)
        orderedIDs.insert(source.id, at: destinationIndex)

        pinnedApplicationIDs = orderedIDs
        defaults[.pinnedApplicationIDs] = orderedIDs
    }

    // MARK: - Derived Index & Cache Maintenance

    private func rebuildApplicationIndexes() {
        applicationsByID = Dictionary(applications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        applicationsByBundleID = Dictionary(
            applications.compactMap { app in app.bundleIdentifier.map { ($0, app) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func rebuildDerivedCollections() {
        rebuildPinnedApplications()
        rebuildRecentApplications()
        allAppCategories = ApplicationCategoryBuilder.buildCategories(from: applications)
    }

    private func rebuildPinnedApplications() {
        let pinned = pinnedApplicationIDs.compactMap { applicationsByID[$0] }
        cachedPinnedApplications = pinned.isEmpty ? defaultPinnedApplications : pinned
    }

    private func rebuildRecentApplications() {
        cachedRecentApplications = recentApplicationIDs.compactMap { applicationsByID[$0] }
    }

    private func updateNormalizedSearchState() {
        let normalized = ApplicationSearchIndex.normalize(searchText)
        if normalized != normalizedSearchQuery {
            normalizedSearchQuery = normalized
            if normalized.isEmpty {
                invalidateSearchCache()
            } else {
                // Keep cachedSearchQuery & cachedSearchCandidates intact so incremental narrowing can reuse them.
                cachedFilteredApplications = nil
            }
        }
    }

    private func invalidateSearchCache() {
        cachedSearchQuery = nil
        cachedSearchCandidates = nil
        cachedFilteredApplications = nil
    }

    private func prewarmVisibleIcons() {
        var priorityPaths: [String] = []
        priorityPaths.reserveCapacity(48)

        for app in cachedPinnedApplications.prefix(18) {
            priorityPaths.append(app.path)
        }
        for app in cachedRecentApplications.prefix(8) {
            priorityPaths.append(app.path)
        }
        for category in allAppCategories.prefix(8) {
            for app in category.applications.prefix(3) {
                priorityPaths.append(app.path)
            }
        }

        AppIconCache.shared.prewarm(paths: priorityPaths, size: 42)
    }

    private var defaultPinnedApplications: [InstalledApplication] {
        let preferredBundleIDs = [
            "com.apple.Safari",
            "com.apple.mail",
            "com.apple.MobileSMS",
            "com.apple.finder",
            "com.apple.systempreferences",
            "com.apple.Terminal",
            "com.apple.Photos",
            "com.apple.Music",
            "com.apple.Notes",
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.google.Chrome"
        ]

        let preferred = preferredBundleIDs.compactMap { applicationsByBundleID[$0] }
        if preferred.count >= 6 {
            return Array(preferred.prefix(18))
        }

        return Array(applications.prefix(18))
    }

    private func rememberLaunch(_ application: InstalledApplication) {
        recentApplicationIDs.removeAll { $0 == application.id }
        recentApplicationIDs.insert(application.id, at: 0)
        trimRecentApplications()
    }

    private func trimRecentApplications() {
        recentApplicationIDs = Array(recentApplicationIDs.prefix(recentApplicationLimit))
        defaults[.recentApplicationIDs] = recentApplicationIDs
    }

    private func saveApplicationSearchDirectoryBookmarks(_ bookmarks: [Data]) {
        defaults[.applicationSearchDirectoryBookmarks] = bookmarks
        scanner.applicationDirectoryBookmarkData = bookmarks
        let directories = Self.applicationSearchDirectoryURLs(from: bookmarks)
        applicationDirectoryAccess = directories.map(ApplicationDirectoryAccess.init)
        applicationSearchDirectories = directories
    }

    private static func applicationSearchDirectoryURLs(from bookmarks: [Data]) -> [URL] {
        bookmarks.compactMap { bookmarkData in
            ApplicationDirectoryBookmark.resolve(bookmarkData)?.url
        }
    }
}
