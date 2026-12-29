import SwiftUI
import RemoteCore

struct Panel: View {
    let hub: Hub
    let open: (Hub.Section) -> Void

    private func show(_ section: Hub.Section) {
        hub.menuWindow?.orderOut(nil)
        DispatchQueue.main.async { open(section) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let voice = hub.voice {
                VoiceMenu(hub: hub, voice: voice, open: show)
            } else {
                ForEach(TapAction.allCases, id: \.self) { gesture in
                    Button {
                        show(.shortcuts)
                    } label: {
                        HStack(spacing: 8) {
                            ActionLabel(gesture: gesture, highlighted: hub.taps == gesture.rawValue)
                            Spacer(minLength: 4)
                            Keycaps(shortcut: hub.bindings[gesture])
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 31)
                        .contentShape(.rect)
                    }
                    .buttonStyle(HoverStyle())
                    .help(String(localized: "更改\(gesture.label)快捷键"))
                }
            }
            Divider().padding(.horizontal, 6).padding(.vertical, 5)
            HStack(spacing: 4) {
                Button {
                    hub.paused.toggle()
                } label: {
                    Image(systemName: hub.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 28, height: 28)
                }
                .help(hub.paused ? String(localized: "启动监听") : String(localized: "暂停监听"))
                .accessibilityLabel(hub.paused ? String(localized: "启动监听") : String(localized: "暂停监听"))
                Button {
                    show(.device)
                } label: {
                    Text(hub.status).font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .frame(height: 28)
                        .contentShape(.rect)
                }
                .accessibilityLabel("设备设置")
                .accessibilityValue(hub.status)
                .help(hub.hint ?? String(localized: "设备设置"))
                Spacer(minLength: 8)
                Button {
                    show(hub.voice == nil ? hub.section : .device)
                } label: {
                    if hub.voice != nil {
                        Label("设置…", systemImage: "gearshape").labelStyle(.titleAndIcon)
                            .padding(.horizontal, 6).frame(height: 28)
                    } else {
                        Image(systemName: "gearshape").frame(width: 28, height: 28)
                    }
                }
                .keyboardShortcut(",", modifiers: .command)
                .help("设置")
                .accessibilityLabel("设置")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power").frame(width: 28, height: 28)
                }
                .keyboardShortcut("q", modifiers: .command)
                .help("退出")
                .accessibilityLabel("退出")
            }
            .buttonStyle(HoverStyle())
            .padding(.horizontal, 4)
        }
        .padding(9)
        .frame(minWidth: 236)
        .fixedSize()
        .background(PanelWindow(hub: hub))
        .onAppear {
            hub.menuChanged()
            hub.voice?.refresh()
            hub.refresh()
        }
        .onDisappear { hub.menuChanged() }
    }
}

struct HoverStyle: ButtonStyle {
    @ViewState private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .background(
                .primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.055 : 0), in: .rect(cornerRadius: 9)
            )
            .onHover { hovering = $0 }
    }
}

private struct PanelWindow: NSViewRepresentable {
    let hub: Hub
    final class Probe: NSView {
        weak var hub: Hub?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            hub?.menuWindow = window
        }
    }
    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.hub = hub
        return view
    }
    func updateNSView(_ view: Probe, context: Context) {}
}
