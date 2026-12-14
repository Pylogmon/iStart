import AppKit
import Settings
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: StartMenuWindowController?
    private var settingsWindowController: SettingsWindowController?
    private var hotKeyService: HotKeyService?
    private weak var model: StartMenuModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let model = self.resolveModel()
            self.model = model
            model.reloadApplicationsInBackground(force: false)
            self.windowController = StartMenuWindowController(model: model) { [weak self] in
                self?.showSettings()
            }
            self.hotKeyService = HotKeyService { [weak self] in
                self?.toggleStartMenu()
            }
            self.registerCurrentHotKey()
            self.presentSettingsWindowIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyService?.tearDown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        switch resolveModel().dockIconClickBehavior {
        case .openSettings:
            showSettings()
        case .toggleStartMenu:
            toggleStartMenu()
        }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()

        menu.addItem(
            NSMenuItem(
                title: String(localized: "Open Settings"),
                action: #selector(openSettingsFromDockMenu),
                keyEquivalent: ""
            )
        )
        menu.addItem(
            NSMenuItem(
                title: String(localized: "Show Start Menu"),
                action: #selector(showStartMenuFromDockMenu),
                keyEquivalent: ""
            )
        )
        menu.items.forEach { $0.target = self }

        return menu
    }

    func showStartMenu() {
        resolveWindowController().showAndFocusSearch()
    }

    func toggleStartMenu() {
        resolveWindowController().toggle()
    }

    func showSettings() {
        let model = resolveModel()
        model.refreshLoginItemStatus()

        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                panes: [
                    Settings.Pane(
                        identifier: Settings.PaneIdentifier("general"),
                        title: String(localized: "General"),
                        toolbarIcon: settingsIcon(systemName: "gearshape")
                    ) {
                        GeneralSettingsPane(model: model)
                            .frame(width: 540)
                    },
                    Settings.Pane(
                        identifier: Settings.PaneIdentifier("startmenu"),
                        title: String(localized: "Start Menu"),
                        toolbarIcon: settingsIcon(systemName: "square.grid.3x3.fill")
                    ) {
                        StartMenuSettingsPane(model: model)
                            .frame(width: 540)
                    },
                    Settings.Pane(
                        identifier: Settings.PaneIdentifier("shortcut"),
                        title: String(localized: "Shortcut"),
                        toolbarIcon: settingsIcon(systemName: "keyboard")
                    ) {
                        ShortcutSettingsPane(model: model, hotKeySelection: hotKeySelection(for: model))
                            .frame(width: 540)
                    },
                    Settings.Pane(
                        identifier: Settings.PaneIdentifier("applications"),
                        title: String(localized: "Applications"),
                        toolbarIcon: settingsIcon(systemName: "app.dashed")
                    ) {
                        ApplicationSettingsPane(model: model)
                            .frame(width: 600)
                    }
                ]
            )
        }

        settingsWindowController?.show()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        settingsWindowController?.window?.orderFrontRegardless()
    }

    func registerCurrentHotKey() {
        guard let model else { return }
        if hotKeyService == nil {
            hotKeyService = HotKeyService { [weak self] in
                self?.toggleStartMenu()
            }
        }
        model.hotKeyRegistrationStatus = hotKeyService?.register(model.hotKey) ?? .unknown
    }

    func updateHotKey(_ hotKey: HotKey) {
        resolveModel().hotKey = hotKey
        registerCurrentHotKey()
    }

    private func resolveModel() -> StartMenuModel {
        if let model {
            return model
        }

        let model = AppDependencies.startMenuModel
        self.model = model
        return model
    }

    private func resolveWindowController() -> StartMenuWindowController {
        if let windowController {
            return windowController
        }

        let controller = StartMenuWindowController(model: resolveModel()) { [weak self] in
            self?.showSettings()
        }
        windowController = controller
        return controller
    }

    private func presentSettingsWindowIfNeeded() {
        if resolveModel().showSettingsAtLaunch {
            showSettings()
        }
    }

    private func settingsIcon(systemName: String) -> NSImage {
        NSImage(systemSymbolName: systemName, accessibilityDescription: nil)
            ?? NSImage(named: NSImage.applicationIconName)
            ?? NSImage(size: NSSize(width: 24, height: 24))
    }

    private func hotKeySelection(for model: StartMenuModel) -> Binding<HotKey> {
        Binding {
            model.hotKey
        } set: { [weak self] hotKey in
            model.hotKey = hotKey
            self?.registerCurrentHotKey()
        }
    }

    @objc private func openSettingsFromDockMenu() {
        showSettings()
    }

    @objc private func showStartMenuFromDockMenu() {
        showStartMenu()
    }
}
