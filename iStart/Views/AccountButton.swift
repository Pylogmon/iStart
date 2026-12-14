import AppKit
import Collaboration
import SwiftUI

struct AccountButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private let displayName: String = {
        let fullName = NSFullUserName()
        return fullName.isEmpty ? NSUserName() : fullName
    }()

    var body: some View {
        Button {
            SystemSettingsOpener.openDefaultPage()
        } label: {
            HStack(spacing: 10) {
                AccountAvatar(size: 28)

                Text(displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(StartMenuSurface.hoverFill(colorScheme: colorScheme))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.97))
        .onHover { isHovered = $0 }
        .animation(StartMenuAnimations.hover, value: isHovered)
        .help(Text("Open System Settings"))
    }
}

struct AccountAvatar: View {
    let size: CGFloat
    @State private var image: NSImage? = AccountAvatarProvider.cachedImage

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task {
            guard image == nil else { return }
            image = await AccountAvatarProvider.currentUserImage(size: size)
        }
    }
}

@MainActor
enum AccountAvatarProvider {
    private(set) static var cachedImage: NSImage?
    private static var hasAttemptedLoad = false

    static func currentUserImage(size: CGFloat) async -> NSImage? {
        if hasAttemptedLoad {
            return cachedImage
        }
        hasAttemptedLoad = true

        let loaded: NSImage? = await Task.detached(priority: .utility) {
            let authority = CBIdentityAuthority.default()
            guard let identity = CBUserIdentity(posixUID: getuid(), authority: authority),
                  let image = identity.image else {
                return nil
            }

            image.size = NSSize(width: size, height: size)
            return image
        }.value

        cachedImage = loaded
        return loaded
    }
}

enum SystemSettingsOpener {
    static func openDefaultPage() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    static func openSpotlightShortcutsPage() {
        let candidateURLs = [
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts",
            "x-apple.systempreferences:com.apple.preference.keyboard?Shortcuts"
        ]

        for candidateURL in candidateURLs {
            guard let url = URL(string: candidateURL),
                  NSWorkspace.shared.open(url)
            else {
                continue
            }

            return
        }

        openDefaultPage()
    }
}
