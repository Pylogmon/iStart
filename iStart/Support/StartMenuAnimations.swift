import AppKit
import QuartzCore
import SwiftUI

/// Centralized motion tokens and interaction styles for consistent, native macOS feel.
enum StartMenuAnimations {
    static let panelShowDuration: TimeInterval = 0.22
    static let panelHideDuration: TimeInterval = 0.13
    static let panelShowOffset: CGFloat = 26
    static let panelHideOffset: CGFloat = 14

    /// Crisp exponential ease-out curve for panel entrance (fast acceleration, silky deceleration).
    static var panelShowTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
    }

    /// Snappy ease-in curve for panel dismissal.
    static var panelHideTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
    }

    static var sectionSpring: Animation {
        .spring(response: 0.28, dampingFraction: 0.86)
    }

    static var modeSwitchSpring: Animation {
        .spring(response: 0.24, dampingFraction: 0.88)
    }

    static var folderOverlaySpring: Animation {
        .spring(response: 0.26, dampingFraction: 0.84)
    }

    static var selectionGlide: Animation {
        .spring(response: 0.17, dampingFraction: 0.88)
    }

    static var searchTransition: Animation {
        .spring(response: 0.22, dampingFraction: 0.9)
    }

    static var hover: Animation {
        .easeOut(duration: 0.12)
    }

    static var dragReorder: Animation {
        .spring(response: 0.24, dampingFraction: 0.82)
    }

    static var tactilePress: Animation {
        .spring(response: 0.16, dampingFraction: 0.78)
    }

    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}

/// Adaptive lightweight surface colors that sit cleanly over the window's root `.ultraThinMaterial`
/// without stacking redundant CoreAnimation backdrop blur views.
enum StartMenuSurface {
    static func cardFill(colorScheme: ColorScheme, hovered: Bool = false) -> Color {
        if colorScheme == .dark {
            return Color.white.opacity(hovered ? 0.12 : 0.075)
        } else {
            return Color.white.opacity(hovered ? 0.68 : 0.46)
        }
    }

    static func hoverFill(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.055)
    }

    static func pillFill(colorScheme: ColorScheme, hovered: Bool = false) -> Color {
        if colorScheme == .dark {
            return Color.white.opacity(hovered ? 0.15 : 0.09)
        } else {
            return Color.black.opacity(hovered ? 0.09 : 0.055)
        }
    }

    static func searchFieldFill(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.62)
    }

    static func footerFill(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.32)
    }

    static func hairlineBorder(colorScheme: ColorScheme, emphasized: Bool = false) -> Color {
        if colorScheme == .dark {
            return Color.white.opacity(emphasized ? 0.18 : 0.10)
        } else {
            return Color.black.opacity(emphasized ? 0.12 : 0.07)
        }
    }
}

/// Lightweight tactile button style giving subtle press-down feedback while honoring Reduce Motion.
struct TactilePressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.965
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(
                reduceMotion ? nil : StartMenuAnimations.tactilePress,
                value: configuration.isPressed
            )
    }
}
