import AppKit
import Carbon.HIToolbox
import Combine
import QuartzCore
import SwiftUI

@MainActor
final class StartMenuWindowController {
    private enum PresentationState {
        case hidden
        case showing
        case shown
        case hiding
    }

    private let model: StartMenuModel
    private let navigation = StartMenuNavigationController()
    private let panel: StartMenuPanel
    private var hideObserver: AnyCancellable?
    private var presentationState: PresentationState = .hidden
    private var animationGeneration: UInt64 = 0
    private var lastTargetFrame: NSRect?

    init(model: StartMenuModel, onOpenSettings: @escaping () -> Void) {
        self.model = model

        panel = StartMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: StartMenuMetrics.width, height: StartMenuMetrics.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        let contentView = StartMenuView(
            model: model,
            navigation: navigation,
            onOpenSettings: { [weak self] in
                self?.hide(animated: false)
                DispatchQueue.main.async {
                    onOpenSettings()
                }
            }
        )
        let hostingView = NSHostingView(rootView: contentView)
        // The panel owns its frame, so extra min/ideal/max size measurements are unnecessary.
        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.layer?.cornerRadius = 18
        hostingView.layer?.cornerCurve = .continuous
        hostingView.layer?.masksToBounds = true

        panel.contentView = hostingView
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.title = "iStart"

        panel.onEscapePressed = { [weak self] in
            guard let self else { return }
            if !self.navigation.handleEscape() {
                self.hide(animated: true)
            }
        }
        panel.onMoveSelectionDown = { [weak self] in
            self?.navigation.moveSelectionDown()
        }
        panel.onMoveSelectionUp = { [weak self] in
            self?.navigation.moveSelectionUp()
        }
        panel.onOpenSelection = { [weak self] in
            self?.navigation.openSelection()
        }
        panel.onResignKey = { [weak self] in
            self?.hide(animated: true)
        }

        model.onRequestHide = { [weak self] in
            self?.hide(animated: true)
        }

        hideObserver = NotificationCenter.default.publisher(for: .startMenuShouldHide)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.hide(animated: true) }
            }
    }

    func toggle() {
        switch presentationState {
        case .shown, .showing:
            hide(animated: true)
        case .hidden, .hiding:
            showAndFocusSearch()
        }
    }

    func showAndFocusSearch() {
        animationGeneration &+= 1
        let generation = animationGeneration
        presentationState = .showing

        model.reloadApplicationsInBackground(force: false)
        // Prepare state before revealing so frame 0 renders the final layout without a mid-animation jump.
        model.prepareForPresentation()

        let targetFrame = targetPanelFrame()
        lastTargetFrame = targetFrame

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            navigation.isPanelContentVisible = true
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 1
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            model.focusSearch()
            presentationState = .shown
            return
        }

        let startFrame = targetFrame.offsetBy(dx: 0, dy: -StartMenuAnimations.panelShowOffset)
        if !panel.isVisible {
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0
        }
        navigation.isPanelContentVisible = false

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.focusSearch()

        // Trigger subtle GPU-accelerated content settle synchronized with window slide+fade.
        navigation.isPanelContentVisible = true

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = StartMenuAnimations.panelShowDuration
            context.timingFunction = StartMenuAnimations.panelShowTimingFunction
            context.allowsImplicitAnimation = true

            panel.animator().setFrame(targetFrame, display: true)
            panel.animator().alphaValue = 1
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == generation else { return }
                self.presentationState = .shown
            }
        })
    }

    func hide(animated: Bool = true) {
        guard presentationState != .hidden else { return }

        animationGeneration &+= 1
        let generation = animationGeneration

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion || !panel.isVisible {
            presentationState = .hidden
            navigation.isPanelContentVisible = false
            panel.alphaValue = 0
            panel.orderOut(nil)
            return
        }

        presentationState = .hiding
        navigation.isPanelContentVisible = false

        let baseFrame = lastTargetFrame ?? panel.frame
        let dismissFrame = baseFrame.offsetBy(dx: 0, dy: -StartMenuAnimations.panelHideOffset)

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = StartMenuAnimations.panelHideDuration
            context.timingFunction = StartMenuAnimations.panelHideTimingFunction
            context.allowsImplicitAnimation = true

            panel.animator().setFrame(dismissFrame, display: false)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == generation else { return }
                self.presentationState = .hidden
                self.panel.orderOut(nil)
            }
        })
    }

    private func targetPanelFrame() -> NSRect {
        let screen = screenContainingMouse() ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(StartMenuMetrics.width, visibleFrame.width - 32)
        let height = min(StartMenuMetrics.height, visibleFrame.height - 48)
        let x = round(visibleFrame.midX - width / 2)
        let y = round(visibleFrame.minY + 18)

        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func screenContainingMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
    }
}

enum StartMenuMetrics {
    static let width: CGFloat = 720
    static let height: CGFloat = 760
}

final class StartMenuPanel: NSPanel {
    var onEscapePressed: (() -> Void)?
    var onMoveSelectionDown: (() -> Void)?
    var onMoveSelectionUp: (() -> Void)?
    var onOpenSelection: (() -> Void)?
    var onResignKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isHandlingMarkedTextInput {
            switch Int(event.keyCode) {
            case kVK_Escape:
                onEscapePressed?()
                return
            case kVK_DownArrow:
                onMoveSelectionDown?()
                return
            case kVK_UpArrow:
                onMoveSelectionUp?()
                return
            case kVK_Return, kVK_ANSI_KeypadEnter:
                onOpenSelection?()
                return
            default:
                break
            }
        }

        super.sendEvent(event)
    }

    private var isHandlingMarkedTextInput: Bool {
        guard let textInputClient = firstResponder as? NSTextInputClient else {
            return false
        }

        return textInputClient.hasMarkedText()
    }

    override func resignKey() {
        super.resignKey()

        if isVisible {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible, !self.isKeyWindow else { return }
                self.onResignKey?()
            }
        }
    }
}
