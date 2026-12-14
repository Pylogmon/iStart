import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StartMenuView: View {
    @ObservedObject var model: StartMenuModel
    var navigation: StartMenuNavigationController = StartMenuNavigationController()
    var onOpenSettings: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPinnedExpanded = false
    @State private var isRecommendedExpanded = false
    @State private var allAppsDisplayMode: AllAppsDisplayMode
    @State private var selectedCategory: ApplicationCategory?
    @State private var draggedPinnedApplication: InstalledApplication?
    @State private var selectedSearchResultID: String?
    @State private var contentWidth: CGFloat = StartMenuMetrics.width - 68
    @State private var isSettingsButtonHovered = false
    @FocusState private var searchFocused: Bool
    @Namespace private var searchSelectionNamespace

    private let pinnedColumnCount = 6
    private let recommendedColumnCount = 2
    private let pinnedColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)
    private let recommendedColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
    private let categoryColumns = [GridItem(.adaptive(minimum: ApplicationCategoryLayout.cardSize), spacing: 10)]

    init(
        model: StartMenuModel,
        navigation: StartMenuNavigationController = StartMenuNavigationController(),
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.model = model
        self.navigation = navigation
        self.onOpenSettings = onOpenSettings
        _allAppsDisplayMode = State(initialValue: model.defaultAllAppsDisplayMode)
    }

    private var pinnedCollapsedLimit: Int {
        model.pinnedApplicationRowCount * pinnedColumnCount
    }

    private var recommendedCollapsedLimit: Int {
        model.recommendedApplicationRowCount * recommendedColumnCount
    }

    private var recommendedIconLeadingPadding: CGFloat {
        let columnSpacing: CGFloat = 8
        let columnWidth = max((contentWidth - columnSpacing * 5) / 6, 0)
        return max((columnWidth - 42) / 2, 0)
    }

    private var visiblePinnedApplications: [InstalledApplication] {
        let pinned = model.pinnedApplications
        if isPinnedExpanded || pinned.count <= pinnedCollapsedLimit {
            return pinned
        }
        return Array(pinned.prefix(pinnedCollapsedLimit))
    }

    private var visibleRecentApplications: [InstalledApplication] {
        let recent = model.recentApplications
        if isRecommendedExpanded || recent.count <= recommendedCollapsedLimit {
            return recent
        }
        return Array(recent.prefix(recommendedCollapsedLimit))
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 34)
                .padding(.top, 28)
                .padding(.bottom, 18)

            ZStack(alignment: .top) {
                if model.isSearching {
                    searchResultsSection
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .offset(y: 6))
                        )
                } else {
                    homeSection
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .offset(y: -4))
                        )
                }
            }
            .animation(
                StartMenuAnimations.resolved(StartMenuAnimations.searchTransition, reduceMotion: reduceMotion),
                value: model.isSearching
            )
            .padding(.horizontal, 34)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            let measured = max(proxy.size.width - 68, 0)
                            if abs(measured - contentWidth) > 0.5 {
                                contentWidth = measured
                            }
                        }
                        .onChange(of: proxy.size.width) { _, newWidth in
                            let measured = max(newWidth - 68, 0)
                            if abs(measured - contentWidth) > 0.5 {
                                contentWidth = measured
                            }
                        }
                }
            }

            footer
        }
        .scaleEffect(
            navigation.isPanelContentVisible || reduceMotion ? 1.0 : 0.985,
            anchor: .bottom
        )
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.sectionSpring, reduceMotion: reduceMotion),
            value: navigation.isPanelContentVisible
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    colorScheme == .dark ? Color.white.opacity(0.20) : Color.white.opacity(0.45),
                    lineWidth: 1
                )
        }
        .overlay {
            CategoryFolderOverlay(
                selectedCategory: selectedCategory,
                isPinned: { model.isPinned($0) },
                onLaunch: { launch($0) },
                onTogglePinned: { model.togglePinned($0) },
                onClose: { closeSelectedCategory() }
            )
        }
        .onAppear {
            allAppsDisplayMode = model.defaultAllAppsDisplayMode
            wireNavigationHandlers()
            model.focusSearch()
        }
        .onChange(of: navigation.isPanelContentVisible) { _, isVisible in
            if !isVisible {
                draggedPinnedApplication = nil
            }
        }
        .onChange(of: model.homeResetToken) {
            isPinnedExpanded = false
            isRecommendedExpanded = false
            selectedCategory = nil
            selectedSearchResultID = nil
            draggedPinnedApplication = nil
        }
        .onChange(of: model.searchFocusToken) {
            searchFocused = true
            allAppsDisplayMode = model.defaultAllAppsDisplayMode
        }
        .onChange(of: model.searchText) {
            selectFirstSearchResult()
        }
        .onChange(of: model.applications) {
            if let categoryID = selectedCategory?.id {
                selectedCategory = model.allAppCategories.first { $0.id == categoryID }
            }
            validateSelectedSearchResult()
        }
    }

    // MARK: - Search Field

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(searchFocused ? Color.accentColor : Color.secondary)
                .animation(
                    StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
                    value: searchFocused
                )

            TextField(String(localized: "Search for apps"), text: $model.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .font(.system(size: 15))
                .onSubmit {
                    openSelectedSearchResult()
                }

            if !model.searchText.isEmpty {
                Button {
                    withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.searchTransition, reduceMotion: reduceMotion)) {
                        model.searchText = ""
                    }
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(TactilePressButtonStyle(pressedScale: 0.88))
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(
            StartMenuSurface.searchFieldFill(colorScheme: colorScheme),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    searchFocused
                        ? Color.accentColor.opacity(0.75)
                        : StartMenuSurface.hairlineBorder(colorScheme: colorScheme, emphasized: true),
                    lineWidth: searchFocused ? 1.5 : 1
                )
        }
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
            value: searchFocused
        )
    }

    // MARK: - Home Section

    private var homeSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                pinnedSection

                if model.showsRecommendedSection {
                    recommendedSection
                }

                allAppsSection
            }
            .padding(.vertical, 2)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.automatic)
    }

    private var pinnedSection: some View {
        let pinnedApps = model.pinnedApplications
        let visibleApps = visiblePinnedApplications

        return VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(
                title: String(localized: "Pinned"),
                trailing: pinnedApps.count > pinnedCollapsedLimit
                    ? String(localized: isPinnedExpanded ? "Collapse" : "Expand")
                    : nil,
                isExpanded: isPinnedExpanded
            ) {
                withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.sectionSpring, reduceMotion: reduceMotion)) {
                    isPinnedExpanded.toggle()
                }
            }

            LazyVGrid(columns: pinnedColumns, spacing: 14) {
                ForEach(visibleApps) { application in
                    let isDragged = draggedPinnedApplication?.id == application.id
                    ApplicationTile(application: application, isPinned: model.isPinned(application)) {
                        launch(application)
                    } onTogglePinned: {
                        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.sectionSpring, reduceMotion: reduceMotion)) {
                            model.togglePinned(application)
                        }
                    }
                    .opacity(isDragged ? 0.35 : 1)
                    .scaleEffect(isDragged && !reduceMotion ? 0.92 : 1)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.94))
                    )
                    .onDrag {
                        draggedPinnedApplication = application
                        return NSItemProvider(object: application.id as NSString)
                    }
                    .onDrop(
                        of: [.text],
                        delegate: PinnedApplicationDropDelegate(
                            destination: application,
                            draggedApplication: $draggedPinnedApplication,
                            model: model,
                            reduceMotion: reduceMotion
                        )
                    )
                }
            }
            .animation(
                StartMenuAnimations.resolved(StartMenuAnimations.dragReorder, reduceMotion: reduceMotion),
                value: model.pinnedApplicationIDs
            )
            .onDrop(
                of: [.text],
                delegate: PinnedDragCleanupDropDelegate(draggedApplication: $draggedPinnedApplication)
            )
        }
    }

    private var recommendedSection: some View {
        let recentApps = model.recentApplications
        let visibleApps = visibleRecentApplications

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(
                title: String(localized: "Recommended"),
                trailing: recentApps.count > recommendedCollapsedLimit
                    ? String(localized: isRecommendedExpanded ? "Collapse" : "Expand")
                    : nil,
                isExpanded: isRecommendedExpanded
            ) {
                withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.sectionSpring, reduceMotion: reduceMotion)) {
                    isRecommendedExpanded.toggle()
                }
            }

            if let launchError = model.launchError {
                Label(launchError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        StartMenuSurface.cardFill(colorScheme: colorScheme),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if recentApps.isEmpty {
                ContentUnavailableView(
                    String(localized: "No recent apps"),
                    systemImage: "clock",
                    description: Text("Launched apps will appear here.")
                )
                .frame(maxWidth: .infinity, minHeight: 118)
                .background(
                    StartMenuSurface.cardFill(colorScheme: colorScheme),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            } else {
                LazyVGrid(columns: recommendedColumns, spacing: 10) {
                    ForEach(visibleApps) { application in
                        RecommendedApplicationRow(
                            application: application,
                            iconLeadingPadding: recommendedIconLeadingPadding
                        ) {
                            launch(application)
                        }
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.96))
                        )
                    }
                }
            }
        }
    }

    // MARK: - Search Results Section

    private var searchResultsSection: some View {
        let allMatches = model.filteredApplications
        let visibleResults = Array(allMatches.prefix(80))

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(
                title: String(localized: "Best match"),
                trailing: String.localizedStringWithFormat(String(localized: "%lld results"), allMatches.count)
            )

            if visibleResults.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(visibleResults) { application in
                                SearchResultRow(
                                    application: application,
                                    isPinned: model.isPinned(application),
                                    isSelected: selectedSearchResultID == application.id,
                                    selectionNamespace: searchSelectionNamespace
                                ) {
                                    launch(application)
                                } onTogglePinned: {
                                    model.togglePinned(application)
                                }
                                .id(application.id)
                            }
                        }
                        .padding(.vertical, 2)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: selectedSearchResultID) { _, newSelection in
                        guard let newSelection else { return }
                        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.selectionGlide, reduceMotion: reduceMotion)) {
                            proxy.scrollTo(newSelection, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: - All Apps Section

    private var allAppsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            allAppsHeader

            Group {
                switch allAppsDisplayMode {
                case .categories:
                    LazyVGrid(columns: categoryColumns, spacing: 12) {
                        ForEach(model.allAppCategories) { category in
                            ApplicationCategoryCard(category: category) { application in
                                launch(application)
                            } onOpenCategory: {
                                openSelectedCategory(category)
                            }
                        }
                    }
                    .transition(.opacity)
                case .list:
                    LazyVStack(spacing: 6) {
                        ForEach(model.applications) { application in
                            SearchResultRow(
                                application: application,
                                isPinned: model.isPinned(application),
                                isSelected: false
                            ) {
                                launch(application)
                            } onTogglePinned: {
                                model.togglePinned(application)
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(
                StartMenuAnimations.resolved(StartMenuAnimations.modeSwitchSpring, reduceMotion: reduceMotion),
                value: allAppsDisplayMode
            )
        }
    }

    private var allAppsHeader: some View {
        HStack {
            Text(String(localized: "All apps"))
                .font(.system(size: 14, weight: .semibold))

            Text(String.localizedStringWithFormat(String(localized: "%lld apps"), model.applications.count))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            Menu {
                ForEach(AllAppsDisplayMode.allCases) { mode in
                    Button {
                        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.modeSwitchSpring, reduceMotion: reduceMotion)) {
                            allAppsDisplayMode = mode
                        }
                    } label: {
                        Label(mode.title, systemImage: allAppsDisplayMode == mode ? "checkmark" : mode.systemImage)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: allAppsDisplayMode.systemImage)
                    Text(allAppsDisplayMode.title)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(StartMenuSurface.pillFill(colorScheme: colorScheme), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(StartMenuSurface.hairlineBorder(colorScheme: colorScheme))
                .frame(height: 1)

            HStack {
                AccountButton()

                Spacer()

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isSettingsButtonHovered ? .primary : .secondary)
                        .frame(width: 30, height: 30)
                        .background {
                            if isSettingsButtonHovered {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(StartMenuSurface.hoverFill(colorScheme: colorScheme))
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(TactilePressButtonStyle(pressedScale: 0.92))
                .onHover { isSettingsButtonHovered = $0 }
                .animation(
                    StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
                    value: isSettingsButtonHovered
                )
                .help("Settings")
            }
            .padding(.horizontal, 28)
            .frame(height: 60)
            .background(StartMenuSurface.footerFill(colorScheme: colorScheme))
        }
    }

    // MARK: - Actions & Keyboard Navigation

    private func wireNavigationHandlers() {
        navigation.onMoveSelectionDown = {
            moveSearchSelection(by: 1)
        }
        navigation.onMoveSelectionUp = {
            moveSearchSelection(by: -1)
        }
        navigation.onOpenSelection = {
            openSelectedSearchResult()
        }
        navigation.onHandleEscape = {
            if selectedCategory != nil {
                closeSelectedCategory()
                return true
            }
            return false
        }
    }

    private func openSelectedCategory(_ category: ApplicationCategory) {
        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.folderOverlaySpring, reduceMotion: reduceMotion)) {
            selectedCategory = category
        }
    }

    private func closeSelectedCategory() {
        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.folderOverlaySpring, reduceMotion: reduceMotion)) {
            selectedCategory = nil
        }
    }

    private func launch(_ application: InstalledApplication) {
        model.launch(application)
    }

    private var currentSearchResults: ArraySlice<InstalledApplication> {
        model.filteredApplications.prefix(80)
    }

    private func selectFirstSearchResult() {
        guard model.isSearching else {
            selectedSearchResultID = nil
            return
        }

        if selectedCategory != nil {
            selectedCategory = nil
        }
        selectedSearchResultID = currentSearchResults.first?.id
    }

    private func validateSelectedSearchResult() {
        guard model.isSearching else {
            selectedSearchResultID = nil
            return
        }

        let results = currentSearchResults
        if let selectedSearchResultID,
           results.contains(where: { $0.id == selectedSearchResultID }) {
            return
        }

        selectedSearchResultID = results.first?.id
    }

    private func moveSearchSelection(by offset: Int) {
        guard model.isSearching else { return }
        let results = currentSearchResults
        guard !results.isEmpty else { return }

        let targetID: String?
        if let currentID = selectedSearchResultID,
           let currentIndex = results.firstIndex(where: { $0.id == currentID }) {
            let nextIndex = min(max(currentIndex + offset, results.startIndex), results.index(before: results.endIndex))
            targetID = results[nextIndex].id
        } else {
            targetID = results.first?.id
        }

        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.selectionGlide, reduceMotion: reduceMotion)) {
            selectedSearchResultID = targetID
        }
    }

    private func openSelectedSearchResult() {
        guard model.isSearching else { return }
        let results = currentSearchResults

        guard let application = selectedSearchResultID.flatMap({ id in results.first { $0.id == id } }) ?? results.first else {
            return
        }

        launch(application)
    }
}

// MARK: - Section Header

private struct SectionHeaderView: View {
    let title: String
    var trailing: String? = nil
    var isExpanded: Bool? = nil
    var action: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 14, weight: .semibold))

            Spacer()

            if let action, let trailing {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(trailing)
                        if let isExpanded {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        StartMenuSurface.pillFill(colorScheme: colorScheme, hovered: isHovered),
                        in: Capsule()
                    )
                }
                .buttonStyle(TactilePressButtonStyle(pressedScale: 0.95))
                .onHover { isHovered = $0 }
                .animation(
                    StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
                    value: isHovered
                )
            } else if let trailing {
                Text(trailing)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        StartMenuSurface.pillFill(colorScheme: colorScheme),
                        in: Capsule()
                    )
            }
        }
    }
}

// MARK: - Drag & Drop Delegates

private struct PinnedApplicationDropDelegate: DropDelegate {
    let destination: InstalledApplication
    @Binding var draggedApplication: InstalledApplication?
    let model: StartMenuModel
    let reduceMotion: Bool

    func dropEntered(info: DropInfo) {
        guard let draggedApplication, draggedApplication.id != destination.id else { return }

        withAnimation(StartMenuAnimations.resolved(StartMenuAnimations.dragReorder, reduceMotion: reduceMotion)) {
            model.movePinnedApplication(draggedApplication, toPositionOf: destination)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedApplication = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

private struct PinnedDragCleanupDropDelegate: DropDelegate {
    @Binding var draggedApplication: InstalledApplication?

    func performDrop(info: DropInfo) -> Bool {
        draggedApplication = nil
        return true
    }
}
