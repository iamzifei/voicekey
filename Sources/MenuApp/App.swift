import AppKit
import Carbon
import SwiftUI
import ServiceManagement

@main
struct MenuApplication: App {
    @NSApplicationDelegateAdaptor(AppController.self) private var app

    init() {
        if CommandLine.arguments.contains("--remove-login") {
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try? SMAppService.mainApp.unregister()
            }
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(hub: app.hub, open: app.show)
        } label: {
            Image(systemName: app.hub.paused ? "mic.slash" : "mic.fill")
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel((app.hub.voice == nil ? "配对键" : "DJI VoiceKey") + "，" + app.hub.status)
                .help(app.hub.voice == nil ? "配对键" : "DJI VoiceKey · " + app.hub.status)
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { app.show(app.hub.settingsSection) }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let hub = Hub()
    private var window: NSWindow?
    private let instance = Instance()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if VOICE_BENCHMARK
            if CommandLine.arguments.contains("--benchmark") {
                Task {
                    await VoiceBenchmark.run()
                    NSApp.terminate(nil)
                }
                return
            }
        #endif
        #if DEBUG
            if CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            if let index = CommandLine.arguments.firstIndex(of: "--snapshots"),
                CommandLine.arguments.count > index + 1
            {
                Snapshots.run(directory: CommandLine.arguments[index + 1])
                return
            }
            // A named UI preview can run alongside the authorized release.
            // Never acquire the receiver, request permissions or post events.
            if Bundle.main.bundleIdentifier == VoiceBridge.identifier + ".voice-preview" {
                if hub.dockVisible { hub.setDock(true) { NSApp.setActivationPolicy($0) } }
                hub.inspectComponent()
                hub.prepareControls()
                show(.device)
                return
            }
        #endif
        guard instance.acquire() else {
            instance.activateOwner()
            NSApp.terminate(nil)
            return
        }
        if hub.dockVisible { hub.setDock(true) { NSApp.setActivationPolicy($0) } }
        hub.update.showAfterRestart = { [weak self] in self?.window?.isVisible == true }
        hub.update.willRestart = { NSApp.terminate(nil) }
        hub.start()
        // Opening from Finder must also work if the menu item is hidden.
        // A login launch stays in the menu bar without taking focus.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        let background =
            reason == keyAELaunchedAsLogInItem || reason == keyAELaunchedAsServiceItem
            || CommandLine.arguments.contains("--background")
        if !background || CommandLine.arguments.contains("--settings") { show(hub.section) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Avoid muting the remote by reopening a previously closed test.
        show(hub.practicing ? hub.section : hub.settingsSection)
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard hub.voice != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "设置…", action: #selector(openDevice), keyEquivalent: "").target = self
        menu.addItem(withTitle: "快捷键…", action: #selector(openShortcuts), keyEquivalent: "").target = self
        return menu
    }

    @objc private func openDevice() { show(hub.settingsSection) }
    @objc private func openShortcuts() { show(.shortcuts) }

    func show(_ section: Hub.Section) {
        hub.section = section
        hub.practicing = section == .practice
        hub.editing = nil
        hub.shortcutIssue = nil
        if window == nil {
            let nativeToolbar = hub.voice != nil
            let panel = NSWindow(
                contentRect: NSRect(origin: .zero, size: hub.settingsSize),
                styleMask: nativeToolbar ? [.titled, .closable] : [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false)
            if !nativeToolbar {
                panel.titleVisibility = .hidden
                panel.titlebarAppearsTransparent = true
            }
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = true
            panel.backgroundColor = .windowBackgroundColor
            panel.delegate = self
            let view = NSHostingView(
                rootView: SettingsView(hub: hub) { [weak panel] title, size in
                    guard let panel else { return }
                    if let toolbar = panel.toolbar as? VoiceSettingsToolbar {
                        toolbar.selectCurrentPane()
                        return
                    }
                    panel.title = title
                    // Keep the title bar and tabs stationary as the pane changes.
                    var frame = panel.frame
                    frame.origin.y = frame.maxY - size.height
                    frame.size = size
                    let next = panel.constrainFrameRect(frame, to: panel.screen)
                    if panel.frame != next { panel.setFrame(next, display: true) }
                })
            view.safeAreaRegions = []
            view.sizingOptions = []
            panel.contentView = view
            if nativeToolbar { VoiceSettingsToolbar(hub: hub).install(on: panel) }
            panel.center()
            panel.setFrameAutosaveName("SettingsFrame")
            window = panel
        }
        guard let window else { return }
        window.title = section.title
        // MenuBarExtra surrenders activation as it dismisses. Bring this
        // particular window forward even if the previous app is still active.
        // Never keep a floating level above the user's editor.
        if window.isMiniaturized { window.deminiaturize(nil) }
        if NSApp.isHidden { NSApp.unhide(nil) }
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible, !window.isKeyWindow else { return }
            NSApp.activate()
            window.orderFrontRegardless()
            window.makeKey()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        hub.voice?.refresh()
        hub.refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        hub.editing = nil
        hub.shortcutIssue = nil
    }

    func windowWillClose(_ notification: Notification) {
        hub.editing = nil
        hub.practicing = false
    }

    func applicationWillTerminate(_ notification: Notification) { hub.stop() }
}
