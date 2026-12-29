#if VOICE_BENCHMARK
    import AppKit
    import RemoteCore
    import SwiftUI

    /// Built only for Scripts/build.sh voice-benchmark. Reuse production views
    /// and event constructors, but never open the radio, capture or post keys.
    enum VoiceBenchmark {
        static func ms() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

        static func report(_ name: String, _ samples: [Double]) {
            let values = samples.sorted()
            let median = values[values.count / 2]
            let p95 = values[Int(ceil(Double(values.count) * 0.95)) - 1]
            print(
                name, "n=\(values.count)", String(format: "p50=%.4f p95=%.4f max=%.4f ms", median, p95, values.last!))
        }

        static func run() async {
            let domain = "voice.benchmark." + UUID().uuidString
            let prefs = UserDefaults(suiteName: domain)!
            defer { prefs.removePersistentDomain(forName: domain) }
            let hub = Hub(defaults: prefs, voiceMode: true)
            let voice = hub.voice!
            hub.prepareControls()
            var posted = 0
            var commands: [Double] = []
            // A synthetic machine with no Doubao installed uses the same key.
            if voice.version == nil { voice.select(.custom); _ = voice.save(Shortcut(61)) }
            for index in 0..<3100 {
                let start = ms()
                voice.handle(.dictate, target: .codex, blocked: nil, switchSource: { _ in false }) { key in
                    posted += Focus.events(for: key, deviceFlags: true).count
                    return true
                }
                if index >= 100 { commands.append(ms() - start) }
            }
            precondition(posted == 6200)
            report("route + construct (no AX, no post)", commands)

            // Alternate mounted panes in an offscreen window. These are CPU
            // update/layout times, not display frame rates or GPU completion.
            let toolbar = VoiceSettingsToolbar(hub: hub)
            let view = NSHostingView(rootView: SettingsView(hub: hub) { _, _ in
                toolbar.selectCurrentPane()
            })
            view.safeAreaRegions = []
            view.sizingOptions = []
            let frame = NSRect(origin: NSPoint(x: -4000, y: -4000), size: hub.settingsSize)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.contentView = view
            toolbar.install(on: window)
            window.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(250))
            var panels = [Double]()
            var menus = [Double]()
            for index in 0..<66 {
                let start = ms()
                hub.section = Hub.Section.allCases[(index + 1) % 3]
                window.setContentSize(hub.settingsSize)
                view.layoutSubtreeIfNeeded()
                if index >= 6 {
                    panels.append(ms() - start)
                } else if index < 3 {
                    print("first", hub.section.rawValue, ms() - start, "ms")
                }
                try? await Task.sleep(for: .milliseconds(24))
                let menuStart = ms()
                let menu = NSHostingView(rootView: Panel(hub: hub, open: { _ in }))
                menu.setFrameSize(menu.fittingSize)
                menu.layoutSubtreeIfNeeded()
                precondition(menu.frame.height > 100)
                if index >= 6 { menus.append(ms() - menuStart) }
            }
            window.orderOut(nil)
            window.contentView = nil
            window.close()
            report("settings change + layout", panels)
            report("menu create + layout", menus)

            var elapsed: [Double] = []
            let input = Interaction()
            input.reset(.fast)
            for _ in 0..<24 {
                let start = ms()
                var finished: Double?
                input.onResult = { action, focus in
                    precondition(action == .dictate && focus == nil)
                    finished = ms()
                }
                input.usb(true, at: uptimeMS())
                try? await Task.sleep(for: .milliseconds(55))
                input.usb(false, at: uptimeMS())
                try? await Task.sleep(for: .milliseconds(360))
                if let finished { elapsed.append(finished - start) }
            }
            precondition(elapsed.count == 24)
            report("legacy click detection (includes fast recognition window)", elapsed)
            var releases = [Double]()
            for _ in 0..<100 {
                let direct = Interaction()
                direct.singlePress = true
                direct.modifiers = { [] }
                var start = ms()
                direct.onResult = { action, focus in
                    precondition(action == .dictate && focus == nil)
                    releases.append(ms() - start)
                }
                direct.usb(true, at: uptimeMS())
                start = ms()
                direct.usb(false, at: uptimeMS())
            }
            precondition(releases.count == 100)
            report("Mini 2 single press (release to callback, no AX or post)", releases)
        }
    }
#endif
