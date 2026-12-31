//
//  ContextMenuManager.swift
//  LightsOut
//

import AppKit
import LaunchAtLogin
import Sparkle

class ContextMenuManager {
    private let updateController: SPUUpdater
    private weak var statusItem: NSStatusItem?
    private let turnOnAllDisplays: () -> Void

    init(updateController: SPUUpdater, statusItem: NSStatusItem, turnOnAllDisplays: @escaping () -> Void) {
        self.turnOnAllDisplays = turnOnAllDisplays
        self.updateController = updateController
        self.statusItem = statusItem
    }

    func showContextMenu() {
        guard let statusItem = statusItem else { return }
        
        let menu = NSMenu()

        // Turn On All Displays, the shortcut itself is registered globally
        let turnOnAllItem = NSMenuItem(
            title: "Turn On All Displays",
            action: #selector(turnOnAll),
            keyEquivalent: "l"
        )
        turnOnAllItem.keyEquivalentModifierMask = [.control, .option, .command]
        turnOnAllItem.target = self
        menu.addItem(turnOnAllItem)

        menu.addItem(NSMenuItem.separator())

        // Launch at Login
        let launchAtLoginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.state = LaunchAtLogin.isEnabled ? .on : .off
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        // Check for Updates
        let checkForUpdatesItem = NSMenuItem(
            title: "Check for Updates",
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        )
        checkForUpdatesItem.target = self
        menu.addItem(checkForUpdatesItem)

        // Automatic Updates Toggle Item
        let autoUpdatesOn = updateController.automaticallyChecksForUpdates
        let statusString = autoUpdatesOn ? " On" : " Off"
        let statusColor = autoUpdatesOn ? NSColor.systemGreen : NSColor.systemRed
        let attributedTitle = NSMutableAttributedString(string: "Automatic Update Checks: ")
        let statusAttr = NSAttributedString(string: statusString, attributes: [.foregroundColor: statusColor])
        attributedTitle.append(statusAttr)

        let autoUpdateItem = NSMenuItem()
        autoUpdateItem.attributedTitle = attributedTitle
        autoUpdateItem.action = #selector(toggleAutomaticUpdates)
        autoUpdateItem.target = self
        menu.addItem(autoUpdateItem)

        menu.addItem(NSMenuItem.separator())

        // Quit
        menu.addItem(NSMenuItem(
            title: "Quit LightsOut Plus",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))

        // Every screen has its own copy of the icon, but the button only knows about one of them.
        // Open the menu where the click was instead of relative to the button.
        statusItem.button?.highlight(true)
        menu.popUp(positioning: nil, at: menuPosition(), in: nil)
        statusItem.button?.highlight(false)
    }

    /// Right below the menu bar of the clicked screen, in screen coordinates.
    private func menuPosition() -> NSPoint {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return mouse }
        // With an automatically hidden menu bar the visible frame reaches the top of the screen.
        let menuBarBottom = min(screen.visibleFrame.maxY, screen.frame.maxY - NSStatusBar.system.thickness)
        return NSPoint(x: mouse.x, y: menuBarBottom)
    }

    @objc private func turnOnAll() {
        turnOnAllDisplays()
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLogin.isEnabled.toggle()
    }

    @objc private func toggleAutomaticUpdates() {
        updateController.automaticallyChecksForUpdates.toggle()
    }

    @objc func checkForUpdates() {
        updateController.checkForUpdates()
    }
}
