import SwiftUI

enum ApplicationCategoryLayout {
    static let cardSize: CGFloat = 150
}

struct ApplicationCategoryCard: View {
    let category: ApplicationCategory
    let onLaunch: (InstalledApplication) -> Void
    let onOpenCategory: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isCardHovered = false
    @State private var isStackHovered = false

    private var hasOverflowStack: Bool {
        category.applications.count > 4
    }

    private var visibleDirectApplications: [InstalledApplication] {
        Array(category.applications.prefix(hasOverflowStack ? 3 : 4))
    }

    private var stackedApplications: [InstalledApplication] {
        Array(category.applications.dropFirst(3).prefix(3))
    }

    var body: some View {
        VStack(spacing: 7) {
            // Static 2x2 grid avoids nesting a LazyVGrid inside the outer All Apps LazyVGrid.
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    directIconSlot(at: 0)
                    directIconSlot(at: 1)
                }
                HStack(spacing: 8) {
                    directIconSlot(at: 2)
                    fourthSlot
                }
            }
            .frame(width: 92, height: 92, alignment: .topLeading)
            .frame(
                width: ApplicationCategoryLayout.cardSize,
                height: ApplicationCategoryLayout.cardSize,
                alignment: .center
            )
            .background(
                StartMenuSurface.cardFill(colorScheme: colorScheme, hovered: isCardHovered),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        StartMenuSurface.hairlineBorder(colorScheme: colorScheme, emphasized: isCardHovered),
                        lineWidth: 1
                    )
            }

            Text(category.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(width: ApplicationCategoryLayout.cardSize)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { isCardHovered = $0 }
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
            value: isCardHovered
        )
    }

    @ViewBuilder
    private func directIconSlot(at index: Int) -> some View {
        if index < visibleDirectApplications.count {
            let application = visibleDirectApplications[index]
            CategoryDirectAppIcon(application: application) {
                onLaunch(application)
            }
        } else {
            Color.clear.frame(width: 42, height: 42)
        }
    }

    @ViewBuilder
    private var fourthSlot: some View {
        if hasOverflowStack {
            Button(action: onOpenCategory) {
                ApplicationIconStack(applications: stackedApplications, isHovered: isStackHovered)
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.92))
            .onHover { isStackHovered = $0 }
        } else {
            directIconSlot(at: 3)
        }
    }
}

private struct CategoryDirectAppIcon: View {
    let application: InstalledApplication
    let onLaunch: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onLaunch) {
            AppIcon(path: application.path, size: 42)
                .frame(width: 42, height: 42)
                .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1.0)
                .animation(
                    StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
                    value: isHovered
                )
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.92))
        .onHover { isHovered = $0 }
        .help(application.name)
    }
}

private struct ApplicationIconStack: View {
    let applications: [InstalledApplication]
    let isHovered: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let restOffsets = [
        CGSize(width: -8, height: 8),
        CGSize(width: 2, height: 2),
        CGSize(width: 9, height: -6)
    ]

    private let hoveredOffsets = [
        CGSize(width: -10, height: 10),
        CGSize(width: 2, height: 1),
        CGSize(width: 11, height: -8)
    ]

    var body: some View {
        ZStack {
            ForEach(Array(applications.enumerated()), id: \.element.id) { index, application in
                let offsets = (isHovered && !reduceMotion) ? hoveredOffsets : restOffsets
                AppIcon(path: application.path, size: 21)
                    .frame(width: 21, height: 21)
                    .offset(index < offsets.count ? offsets[index] : .zero)
                    .scaleEffect(isHovered && !reduceMotion ? 1.06 : 1.0)
            }
        }
        .frame(width: 42, height: 42)
        .contentShape(Rectangle())
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.sectionSpring, reduceMotion: reduceMotion),
            value: isHovered
        )
    }
}

struct CategoryFolderOverlay: View {
    let selectedCategory: ApplicationCategory?
    let isPinned: (InstalledApplication) -> Bool
    let onLaunch: (InstalledApplication) -> Void
    let onTogglePinned: (InstalledApplication) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let folderColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        ZStack {
            if let selectedCategory {
                Rectangle()
                    .fill(Color.black.opacity(colorScheme == .dark ? 0.30 : 0.16))
                    .contentShape(Rectangle())
                    .transition(.opacity)
                    .onTapGesture(perform: onClose)
                    .zIndex(0)

                folderPanel(for: selectedCategory)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .scale(scale: 0.88, anchor: .center)
                                    .combined(with: .offset(y: 12))
                                    .combined(with: .opacity),
                                removal: .scale(scale: 0.95, anchor: .center)
                                    .combined(with: .opacity)
                            )
                    )
                    .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(selectedCategory != nil)
    }

    private func folderPanel(for category: ApplicationCategory) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(category.title)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)

                Text(String.localizedStringWithFormat(String(localized: "%lld apps"), category.applications.count))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(StartMenuSurface.pillFill(colorScheme: colorScheme), in: Circle())
                }
                .buttonStyle(TactilePressButtonStyle(pressedScale: 0.90))
            }

            ScrollView {
                LazyVGrid(columns: folderColumns, spacing: 12) {
                    ForEach(category.applications) { application in
                        FolderAppTile(
                            application: application,
                            isPinned: isPinned(application),
                            onLaunch: { onLaunch(application) },
                            onTogglePinned: { onTogglePinned(application) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 330)
        }
        .padding(20)
        .frame(maxWidth: 430)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(StartMenuSurface.hairlineBorder(colorScheme: colorScheme, emphasized: true), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.24), radius: 28, y: 14)
    }
}

private struct FolderAppTile: View {
    let application: InstalledApplication
    let isPinned: Bool
    let onLaunch: () -> Void
    let onTogglePinned: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onLaunch) {
            VStack(spacing: 7) {
                AppIcon(path: application.path, size: 42)
                    .scaleEffect(isHovered && !reduceMotion ? 1.05 : 1.0)

                Text(verbatim: application.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 28, alignment: .top)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 84)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(StartMenuSurface.hoverFill(colorScheme: colorScheme))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.94))
        .onHover { isHovered = $0 }
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
            value: isHovered
        )
        .contextMenu {
            Button(isPinned ? String(localized: "Unpin from Start") : String(localized: "Pin to Start"), action: onTogglePinned)
        }
    }
}
