import SwiftUI
import AppKit
import Carbon.HIToolbox
import Sparkle

@main
enum Launcher {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == CommandLineTool.argument {
            exit(CommandLineTool.run(Array(arguments.dropFirst())))
        }
        LightsOutApp.main()
    }
}

struct LightsOutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var eventMonitor: Any?
    let displaysViewModel = DisplaysViewModel()
    var updateController: SPUStandardUpdaterController!
    var contextMenuManager: ContextMenuManager!
    var turnOnAllHotKey: GlobalHotKey?
    private var commandServer: CommandServer?
    private var panelScreenID: CGDirectDisplayID?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        popover = NSPopover()
        popover.behavior = .applicationDefined
        
        // Set up the status item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(named: "menubarIcon")
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.popover.isShown == true {
                self?.popover.performClose(nil)
            }
        }
        
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        
        updateController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        
//        #if !DEBUG
        if updateController.updater.automaticallyChecksForUpdates {
            updateController.updater.checkForUpdatesInBackground()
        }
//        #endif
        
        contextMenuManager = ContextMenuManager(
            updateController: updateController.updater,
            statusItem: statusItem,
            turnOnAllDisplays: { [weak self] in self?.displaysViewModel.resetAllDisplays() }
        )
        
        // Works even if no display is on. The context menu shows the same shortcut.
        turnOnAllHotKey = GlobalHotKey(keyCode: kVK_ANSI_L, modifiers: controlKey | optionKey | cmdKey) { [weak self] in
            self?.displaysViewModel.resetAllDisplays()
        }
        if turnOnAllHotKey == nil {
            print("Failed to register the shortcut for turning on all displays.")
        }
        
        commandServer = CommandServer { [weak self] arguments in
            do throws(UsageError) {
                let command = try DisplayCommand(arguments: arguments)
                return self?.displaysViewModel.run(command) ?? CommandResult(errors: ["LightsOut Plus is quitting."])
            } catch {
                return CommandResult(errors: [error.message])
            }
        }
        if commandServer == nil { displaysLog.error("Cannot receive commands from the command line") }
    }

    /// Opening the app while it is running shows the panel, otherwise it would look like nothing happened.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return false
    }

    @objc func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            contextMenuManager.showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard !popover.isShown, let button = statusItem.button else { return }
        
        displaysViewModel.fetchDisplays()
        let contentView = MenuBarView().environmentObject(displaysViewModel)
        popover.contentViewController = NSHostingController(rootView: contentView)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panelScreenID = popover.contentViewController?.view.window?.screen?.displayID
        
        // Ensure the app and popover window become active
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        popover.contentViewController?.view.window?.makeFirstResponder(popover.contentViewController?.view)
    }

    /// When the screen of the panel is turned off, the system moves the panel to the middle of another one.
    @objc private func screensChanged() {
        guard popover.isShown else { return }
        guard NSScreen.screens.contains(where: { $0.displayID == panelScreenID }) else {
            popover.close()
            return
        }
        // The other displays may have been rearranged, which takes a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.popover.isShown, !self.isPanelBelowIcon else { return }
            self.popover.close()
        }
    }
    
    private var isPanelBelowIcon: Bool {
        guard let icon = statusItem.button?.window?.frame,
              let panel = popover.contentViewController?.view.window?.frame else { return false }
        return panel.minX <= icon.midX && icon.midX <= panel.maxX && abs(panel.maxY - icon.minY) < 30
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

#Preview {
    MenuBarView()
        .environmentObject(DisplaysViewModel())
}
