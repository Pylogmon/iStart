import AppKit
import SwiftUI

struct ApplicationTile: View {
    let application: InstalledApplication
    let isPinned: Bool
    let onLaunch: () -> Void
    let onTogglePinned: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onLaunch) {
            VStack(spacing: 8) {
                AppIcon(path: application.path, size: 42)
                    .scaleEffect(isHovered && !reduceMotion ? 1.05 : 1.0)
                    .animation(
                        StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
                        value: isHovered
                    )

                Text(verbatim: application.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 32, alignment: .top)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(StartMenuSurface.hoverFill(colorScheme: colorScheme))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(StartMenuSurface.hairlineBorder(colorScheme: colorScheme), lineWidth: 1)
                        }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.95))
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

struct SearchResultRow: View {
    let application: InstalledApplication
    let isPinned: Bool
    let isSelected: Bool
    var selectionNamespace: Namespace.ID? = nil
    let onLaunch: () -> Void
    let onTogglePinned: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onLaunch) {
            HStack(spacing: 12) {
                AppIcon(path: application.path, size: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: application.name)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)

                    Text(verbatim: application.bundleIdentifier ?? application.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: isPinned ? "pin.fill" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 62)
            .background(rowBackground)
            .overlay {
                if !isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            StartMenuSurface.hairlineBorder(colorScheme: colorScheme, emphasized: isHovered),
                            lineWidth: 1
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.985))
        .onHover { isHovered = $0 }
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
            value: isHovered
        )
        .contextMenu {
            Button(isPinned ? String(localized: "Unpin from Start") : String(localized: "Pin to Start"), action: onTogglePinned)
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StartMenuSurface.cardFill(colorScheme: colorScheme, hovered: isHovered))

            if isSelected {
                selectionHighlight
            }
        }
    }

    @ViewBuilder
    private var selectionHighlight: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let highlight = shape
            .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
            .overlay {
                shape.stroke(Color.accentColor.opacity(0.55), lineWidth: 1)
            }

        if let selectionNamespace, !reduceMotion {
            highlight
                .matchedGeometryEffect(id: "searchSelectionHighlight", in: selectionNamespace)
        } else {
            highlight
        }
    }
}

struct RecommendedApplicationRow: View {
    let application: InstalledApplication
    let iconLeadingPadding: CGFloat
    let onLaunch: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onLaunch) {
            HStack(spacing: 10) {
                AppIcon(path: application.path, size: 42)
                    .scaleEffect(isHovered && !reduceMotion ? 1.04 : 1.0)
                    .animation(
                        StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
                        value: isHovered
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: application.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    Text("Recently opened")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.leading, iconLeadingPadding)
            .padding(.trailing, 12)
            .frame(height: 62)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(StartMenuSurface.hoverFill(colorScheme: colorScheme))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(StartMenuSurface.hairlineBorder(colorScheme: colorScheme), lineWidth: 1)
                        }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.98))
        .onHover { isHovered = $0 }
        .animation(
            StartMenuAnimations.resolved(StartMenuAnimations.hover, reduceMotion: reduceMotion),
            value: isHovered
        )
    }
}

/// Non-blocking application icon view: renders immediately on frame 0 when prewarmed/cached,
/// and loads + pre-rasterizes off the main thread on cache miss to keep scrolling at 120fps.
struct AppIcon: View {
    let path: String
    let size: CGFloat

    @State private var image: NSImage?

    init(path: String, size: CGFloat) {
        self.path = path
        self.size = size
        _image = State(initialValue: AppIconCache.shared.cachedDisplayIcon(forFile: path, size: size))
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .frame(width: size, height: size)
        .task(id: IconRequestKey(path: path, size: size)) {
            if let cached = AppIconCache.shared.cachedDisplayIcon(forFile: path, size: size) {
                image = cached
                return
            }
            let loaded = await AppIconCache.shared.loadDisplayIcon(forFile: path, size: size)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

private struct IconRequestKey: Equatable {
    let path: String
    let size: CGFloat
}
