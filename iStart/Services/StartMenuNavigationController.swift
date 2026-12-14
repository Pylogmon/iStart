import Foundation
import Observation

/// Direct command & presentation bridge between `StartMenuWindowController` / `StartMenuPanel`
/// and `StartMenuView`, avoiding broadcast `NotificationCenter` overhead and supporting layered Escape dismissal.
@MainActor
@Observable
final class StartMenuNavigationController {
    var isPanelContentVisible = true

    @ObservationIgnored var onMoveSelectionDown: (() -> Void)?
    @ObservationIgnored var onMoveSelectionUp: (() -> Void)?
    @ObservationIgnored var onOpenSelection: (() -> Void)?
    /// Returns `true` if Escape was consumed by an inner layer (e.g. closing a category folder overlay).
    @ObservationIgnored var onHandleEscape: (() -> Bool)?

    func moveSelectionDown() {
        onMoveSelectionDown?()
    }

    func moveSelectionUp() {
        onMoveSelectionUp?()
    }

    func openSelection() {
        onOpenSelection?()
    }

    func handleEscape() -> Bool {
        onHandleEscape?() ?? false
    }
}
