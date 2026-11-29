import AppKit
import CoreGraphics
import IOBluetooth

private func reconfigurationCallback(
    display: CGDirectDisplayID,
    flags: CGDisplayChangeSummaryFlags,
    userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo else { return }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()
    DispatchQueue.main.async { delegate.rebuildMenu() }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "display",
            accessibilityDescription: "Monitor Toggle"
        )
        statusItem.menu = NSMenu()
        statusItem.menu!.delegate = self
        rebuildMenu()

        CGDisplayRegisterReconfigurationCallback(
            reconfigurationCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        DisplayControl.restoreAll()
    }

    /// Headphones connect and disconnect without any display event, so the
    /// menu is rebuilt every time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func rebuildMenu() {
        let menu = statusItem.menu!
        menu.removeAllItems()

        let displays = DisplayControl.displays()
        let activeCount = displays.filter(\.isActive).count

        if displays.isEmpty {
            menu.addItem(withTitle: "No displays found", action: nil, keyEquivalent: "")
        }

        for display in displays {
            let item = NSMenuItem(
                title: display.name,
                action: #selector(toggleDisplay(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.state = display.isActive ? .on : .off
            item.representedObject = display

            // Never let the user turn off the last screen they can see.
            if display.isActive && activeCount == 1 {
                item.action = nil
                item.toolTip = "Can't turn off the only active display."
            }
            menu.addItem(item)
        }

        for device in AudioControl.devices() {
            menu.addItem(.separator())
            menu.addItem(withTitle: device.name ?? "Headphones", action: nil, keyEquivalent: "")
            let current = AudioControl.mode(of: device)
            for mode in ListeningMode.allCases {
                let item = NSMenuItem(
                    title: mode.title,
                    action: #selector(setListeningMode(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.state = mode == current ? .on : .off
                item.indentationLevel = 1
                item.representedObject = (device, mode)
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quit)
    }

    @objc private func toggleDisplay(_ sender: NSMenuItem) {
        guard let display = sender.representedObject as? Display else { return }
        if let error = DisplayControl.setEnabled(!display.isActive, for: display.id) {
            presentError(error, display: display.name)
        }
        rebuildMenu()
    }

    @objc private func setListeningMode(_ sender: NSMenuItem) {
        guard let (device, mode) = sender.representedObject as? (IOBluetoothDevice, ListeningMode)
        else { return }
        AudioControl.setMode(mode, for: device)
    }

    private func presentError(_ message: String, display: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't toggle \(display)"
        alert.informativeText = message
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
