import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Pure, AppKit-free state machine tracking open and miniaturized regular windows
/// so the app keeps `.regular` activation policy while any window is visible or minimized
/// in the Dock, and returns to `.accessory` only after the last window is closed.
struct AppWindowLifecycleState: Equatable {
    private(set) var trackedWindowIDs: [String] = []
    private(set) var miniaturizedWindowIDs: Set<String> = []

    var shouldUseRegularActivationPolicy: Bool {
        !trackedWindowIDs.isEmpty
    }

    @discardableResult
    mutating func markPresented(id: String) -> Bool {
        trackedWindowIDs.removeAll { $0 == id }
        trackedWindowIDs.append(id)
        miniaturizedWindowIDs.remove(id)
        return shouldUseRegularActivationPolicy
    }

    @discardableResult
    mutating func markMiniaturized(id: String) -> Bool {
        if !trackedWindowIDs.contains(id) {
            trackedWindowIDs.append(id)
        }
        miniaturizedWindowIDs.insert(id)
        return shouldUseRegularActivationPolicy
    }

    @discardableResult
    mutating func markDeminiaturized(id: String) -> Bool {
        trackedWindowIDs.removeAll { $0 == id }
        trackedWindowIDs.append(id)
        miniaturizedWindowIDs.remove(id)
        return shouldUseRegularActivationPolicy
    }

    @discardableResult
    mutating func markClosed(id: String) -> Bool {
        trackedWindowIDs.removeAll { $0 == id }
        miniaturizedWindowIDs.remove(id)
        return shouldUseRegularActivationPolicy
    }

    func preferredWindowIDForReopen() -> String? {
        if let visibleID = trackedWindowIDs.last(where: { !miniaturizedWindowIDs.contains($0) }) {
            return visibleID
        }
        return trackedWindowIDs.last
    }
}

#if canImport(AppKit)
@MainActor
private final class AppMenuActionTarget: NSObject {
    static let shared = AppMenuActionTarget()

    @objc func openSettings(_ sender: Any?) {
        AppWindowLifecycleManager.shared.onOpenSettings?()
    }
}

@MainActor
final class AppWindowLifecycleManager {
    static let shared = AppWindowLifecycleManager()

    var onOpenSettings: (() -> Void)?

    private final class WeakWindowRef {
        weak var window: NSWindow?
        init(window: NSWindow) {
            self.window = window
        }
    }

    private(set) var state = AppWindowLifecycleState()
    private var windowsByID: [String: WeakWindowRef] = [:]
    private var hasConfiguredMainMenu = false

    private init() {}

    private func windowID(for window: NSWindow) -> String {
        String(describing: ObjectIdentifier(window))
    }

    private func pruneDeadWindows() {
        var deadIDs: [String] = []
        for (id, ref) in windowsByID {
            if ref.window == nil {
                deadIDs.append(id)
            }
        }
        for id in deadIDs {
            windowsByID.removeValue(forKey: id)
            state.markClosed(id: id)
        }
    }

    func present(_ window: NSWindow?) {
        guard let window else { return }
        pruneDeadWindows()
        ensureMainMenu()

        let id = windowID(for: window)
        windowsByID[id] = WeakWindowRef(window: window)
        _ = state.markPresented(id: id)

        if window.isMiniaturized {
            window.deminiaturize(nil)
        }

        let wasAccessory = NSApp.activationPolicy() != .regular
        if wasAccessory {
            NSApp.setActivationPolicy(.regular)
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if wasAccessory {
            DispatchQueue.main.async { [weak window] in
                guard let window else { return }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func windowDidMiniaturize(_ window: NSWindow?) {
        guard let window else { return }
        pruneDeadWindows()
        let id = windowID(for: window)
        windowsByID[id] = WeakWindowRef(window: window)
        _ = state.markMiniaturized(id: id)
        // Intentionally keep `.regular` activation policy while miniaturized so the Dock icon stays visible.
    }

    func windowDidDeminiaturize(_ window: NSWindow?) {
        guard let window else { return }
        pruneDeadWindows()
        let id = windowID(for: window)
        windowsByID[id] = WeakWindowRef(window: window)
        _ = state.markDeminiaturized(id: id)
    }

    func windowWillClose(_ window: NSWindow?) {
        if let window {
            let id = windowID(for: window)
            windowsByID.removeValue(forKey: id)
            _ = state.markClosed(id: id)
        }
        pruneDeadWindows()

        if !state.shouldUseRegularActivationPolicy && NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func handleReopen() -> Bool {
        pruneDeadWindows()
        guard let preferredID = state.preferredWindowIDForReopen(),
              let window = windowsByID[preferredID]?.window
        else {
            return true
        }

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return false
    }

    func ensureMainMenu() {
        let mainMenu: NSMenu
        if let existing = NSApp.mainMenu {
            mainMenu = existing
        } else {
            mainMenu = NSMenu()
            NSApp.mainMenu = mainMenu
        }

        if hasConfiguredMainMenu && mainMenu.items.contains(where: { $0.submenu?.title == "Edit" })
            && mainMenu.items.contains(where: { $0.submenu?.title == "Window" }) {
            return
        }

        if mainMenu.items.isEmpty {
            let appMenuItem = NSMenuItem()
            let appMenu = NSMenu()
            let settingsItem = NSMenuItem(
                title: "Settings…",
                action: #selector(AppMenuActionTarget.openSettings(_:)),
                keyEquivalent: ","
            )
            settingsItem.target = AppMenuActionTarget.shared
            appMenu.addItem(settingsItem)
            appMenu.addItem(NSMenuItem.separator())
            appMenu.addItem(
                withTitle: "Hide Supsidian",
                action: #selector(NSApplication.hide(_:)),
                keyEquivalent: "h"
            )
            let hideOthersItem = NSMenuItem(
                title: "Hide Others",
                action: #selector(NSApplication.hideOtherApplications(_:)),
                keyEquivalent: "h"
            )
            hideOthersItem.keyEquivalentModifierMask = [.command, .option]
            appMenu.addItem(hideOthersItem)
            appMenu.addItem(
                withTitle: "Show All",
                action: #selector(NSApplication.unhideAllApplications(_:)),
                keyEquivalent: ""
            )
            appMenu.addItem(NSMenuItem.separator())
            appMenu.addItem(
                withTitle: "Quit Supsidian",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
            appMenuItem.submenu = appMenu
            mainMenu.addItem(appMenuItem)
        }

        if !mainMenu.items.contains(where: { $0.submenu?.title == "Edit" }) {
            let editMenuItem = NSMenuItem()
            let editMenu = NSMenu(title: "Edit")
            editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
            redoItem.keyEquivalentModifierMask = [.command, .shift]
            editMenu.addItem(redoItem)
            editMenu.addItem(NSMenuItem.separator())
            editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            editMenuItem.submenu = editMenu
            mainMenu.addItem(editMenuItem)
        }

        if !mainMenu.items.contains(where: { $0.submenu?.title == "Window" }) {
            let windowMenuItem = NSMenuItem()
            let windowMenu = NSMenu(title: "Window")
            windowMenu.addItem(
                withTitle: "Minimize",
                action: #selector(NSWindow.performMiniaturize(_:)),
                keyEquivalent: "m"
            )
            windowMenu.addItem(
                withTitle: "Close",
                action: #selector(NSWindow.performClose(_:)),
                keyEquivalent: "w"
            )
            windowMenu.addItem(NSMenuItem.separator())
            windowMenu.addItem(
                withTitle: "Bring All to Front",
                action: #selector(NSApplication.arrangeInFront(_:)),
                keyEquivalent: ""
            )
            windowMenuItem.submenu = windowMenu
            mainMenu.addItem(windowMenuItem)
            NSApp.windowsMenu = windowMenu
        }

        hasConfiguredMainMenu = true
    }
}
#endif
