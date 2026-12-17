import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private let monitor = Monitor()
    private var settingsWindow: NSWindow?
    private var previewWindow: NSWindow?
    private var setupWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        monitor.$phase.receive(on: RunLoop.main).sink { [weak self] phase in self?.updateIcon(phase) }.store(in: &cancellables)
        updateIcon(.disarmed)

        // A security camera should come back by itself after a restart.
        if !UserDefaults.standard.bool(forKey: Keys.loginItemSetUp) {
            UserDefaults.standard.set(true, forKey: Keys.loginItemSetUp)
            try? SMAppService.mainApp.register()
        }

        monitor.startup()
        if !UserDefaults.standard.bool(forKey: Keys.setupDone) { showSetup() }
    }

    // MARK: - Menu bar

    private func updateIcon(_ phase: Monitor.Phase) {
        let symbol: String
        let label: String
        switch phase {
        case .disarmed: symbol = "video.slash"; label = "Vigie: not watching"
        case .arming: symbol = "timer"; label = "Vigie: arming"
        case .armed: symbol = "video.fill"; label = "Vigie: watching"
        case .problem: symbol = "exclamationmark.triangle.fill"; label = "Vigie: problem"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = label
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status: String
        switch monitor.phase {
        case .disarmed: status = "Not watching"
        case .arming(let until):
            let left = max(0, Int(until.timeIntervalSinceNow.rounded()))
            status = "Arming: watching starts in \(left) s"
        case .armed: status = "Watching for motion"
        case .problem(let message): status = "Problem: \(message)"
        }
        menu.addItem(info(status, symbol: "circle.fill"))
        if let last = monitor.lastMotion {
            menu.addItem(info("Motion today: \(monitor.eventsToday), last at \(Fmt.shortTime(last))", symbol: "figure.walk"))
        }
        if let error = monitor.lastSendError {
            menu.addItem(info("Last iMessage failed: \(error)", symbol: "exclamationmark.bubble"))
        }
        if monitor.commandAccess == .needsFullDiskAccess {
            menu.addItem(info("Remote commands need Full Disk Access", symbol: "lock"))
        }
        menu.addItem(.separator())

        if monitor.isArmed {
            menu.addItem(item("Disarm", symbol: "stop.circle", action: #selector(disarm)))
        } else {
            let delay = Settings.armDelay
            let title = delay > 0 ? "Arm (watching starts after \(delayText(delay)))" : "Arm"
            menu.addItem(item(title, symbol: "play.circle", action: #selector(arm)))
        }
        menu.addItem(item("Show Camera…", symbol: "camera.viewfinder", action: #selector(showPreview)))
        menu.addItem(item("Send Test Message", symbol: "paperplane", action: #selector(sendTest)))
        menu.addItem(.separator())
        menu.addItem(item("Open Recordings Folder", symbol: "folder", action: #selector(openFolder)))
        menu.addItem(item("Setup Assistant…", symbol: "checklist", action: #selector(showSetup)))
        menu.addItem(item("Settings…", symbol: "gearshape", action: #selector(showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit Vigie", symbol: nil, action: #selector(quit), key: "q"))
    }

    private func info(_ title: String, symbol: String) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menuItem.isEnabled = false
        menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return menuItem
    }

    private func item(_ title: String, symbol: String?, action: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        if let symbol { menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return menuItem
    }

    private func delayText(_ seconds: Int) -> String {
        seconds >= 60 && seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) s"
    }

    // MARK: - Actions

    @objc private func arm() { monitor.arm(delay: Settings.armDelay) }
    @objc private func disarm() { monitor.disarm() }
    @objc private func sendTest() { monitor.sendTest() }
    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: Media.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Media.folder)
    }

    @objc private func quit() {
        // Quitting on purpose means "stop watching": do not resume at next launch.
        // A system restart does not go through here, so watching resumes after it.
        Settings.armed = false
        NSApp.terminate(nil)
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(monitor: monitor)))
            window.title = "Vigie Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showSetup() {
        if setupWindow == nil {
            let view = SetupView(
                monitor: monitor,
                onShowCamera: { [weak self] in self?.showPreview() },
                onRestart: { [weak self] in self?.relaunch() },
                onDone: { [weak self] in self?.setupWindow?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Vigie"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            setupWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    /// Reopens the app (needed after granting Full Disk Access). Watching state is kept.
    private func relaunch() {
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? reopen.run()
        NSApp.terminate(nil)
    }

    @objc private func showPreview() {
        if previewWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: PreviewView(monitor: monitor)))
            window.title = "Vigie Camera"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 720, height: 500))
            window.center()
            previewWindow = window
        }
        monitor.setPreview(open: true)
        NSApp.activate(ignoringOtherApps: true)
        previewWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === previewWindow {
            monitor.setPreview(open: false)
        }
    }
}
