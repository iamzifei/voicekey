#if DEBUG
    import AppKit
    import ScreenCaptureKit
    import SwiftUI

    /// Documentation export only. No device discovery or keystrokes. Capture
    /// just the view's own window, so native glass is composited by macOS.
    enum Snapshots {
        static func run(directory: String) {
            let domain = "preview." + UUID().uuidString
            let defaults = UserDefaults(suiteName: domain)!
            let hub = Hub(defaults: defaults)
            hub.prepareControls()
            hub.inspectComponent()
            Task {
                do {
                    try await render(hub, directory: directory)
                    defaults.removePersistentDomain(forName: domain)
                    NSApp.terminate(nil)
                } catch {
                    print(error)
                    exit(1)
                }
            }
        }

        private static func render(_ hub: Hub, directory: String) async throws {
            let folder = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                hub.paused = false
                // Exercise the reversible single-speech setting in the same
                // isolated preference domain as the other VoiceKey previews.
                for index in 0...(hub.voice == nil ? 3 : 4) {
                    let single = index == 4
                    if single { hub.paused = false }
                    hub.singleSpeech = single
                    let root: AnyView
                    let isMenu = index == 3
                    if isMenu {
                        hub.practicing = false
                        hub.paused = true
                        root = AnyView(
                            Panel(hub: hub, open: { _ in })
                                .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 16)))
                    } else {
                        hub.section = single ? .shortcuts : Hub.Section.allCases[index]
                        root = AnyView(SettingsView(hub: hub))
                    }
                    let view = NSHostingView(rootView: root)
                    view.safeAreaRegions = []
                    let rect = NSRect(origin: NSPoint(x: -3000, y: -3000), size: view.fittingSize)
                    let window = NSWindow(
                        contentRect: rect,
                        styleMask: isMenu ? [.borderless] : [.titled, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
                    window.titleVisibility = .hidden
                    window.titlebarAppearsTransparent = true
                    window.backgroundColor = isMenu ? .clear : .windowBackgroundColor
                    window.isOpaque = !isMenu
                    window.isReleasedWhenClosed = false
                    window.ignoresMouseEvents = true
                    window.isExcludedFromWindowsMenu = true
                    view.sizingOptions = []
                    window.contentView = view
                    window.setFrame(rect, display: true)
                    window.orderBack(nil)
                    if index == 2 {
                        try await Task.sleep(for: .milliseconds(900))
                        for _ in 0..<(hub.voice == nil ? 3 : 1) { hub.tap(); try await Task.sleep(for: .milliseconds(166)) }
                    }
                    try await Task.sleep(for: .milliseconds(370))
                    view.layoutSubtreeIfNeeded()
                    let page = ["Device", "Shortcuts", "Practice", "Menu", "SingleSpeech"][index]
                    let url = folder.appendingPathComponent(page + (dark ? "-dark.png" : ".png"))
                    if isMenu {
                        // A borderless offscreen extra has no desktop background.
                        // It contains no glass controls and can draw directly.
                        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                        else { throw CocoaError(.fileWriteUnknown) }
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
                    } else {
                        try await export(window, to: url)
                    }
                    window.orderOut(nil)
                    window.contentView = nil
                    window.close()
                }
            }
        }

        private static func export(_ window: NSWindow, to file: URL) async throws {
            let content = try await SCShareableContent.currentProcess
            guard
                let item = content.windows.first(where: {
                    $0.windowID == window.windowNumber && $0.owningApplication?.processID == getpid()
                })
            else { throw CocoaError(.fileNoSuchFile) }
            let filter = SCContentFilter(desktopIndependentWindow: item)
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * 2)
            config.height = Int(window.frame.height * 2)
            config.showsCursor = false
            config.capturesAudio = false
            config.ignoreShadowsSingleWindow = true
            config.ignoreGlobalClipSingleWindow = true
            config.shouldBeOpaque = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try bytes.write(to: file)
        }
    }
#endif
