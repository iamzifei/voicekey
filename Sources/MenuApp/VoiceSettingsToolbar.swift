import AppKit

/// AppKit owns the appearance, selection indicator, focus ring and sizing.
/// The live settings window and the offline preview use the same toolbar.
final class VoiceSettingsToolbar: NSToolbar, NSToolbarDelegate {
    private let hub: Hub
    private weak var window: NSWindow?

    init(hub: Hub) {
        self.hub = hub
        super.init(identifier: "VoiceSettings")
        delegate = self
        allowsUserCustomization = false
        allowsDisplayModeCustomization = false
        displayMode = .iconAndLabel
    }

    func install(on window: NSWindow) {
        self.window = window
        window.toolbarStyle = .preference
        window.toolbar = self
        window.setContentSize(hub.settingsSize)
        selectCurrentPane()
    }

    /// Navigation can also originate in the menu bar or in a settings row.
    /// Keep the title and the selected toolbar item in sync in both cases.
    func selectCurrentPane() {
        selectedItemIdentifier = hub.section.itemID
        window?.title = hub.section.title
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Hub.Section.allCases.map(\.itemID)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarImmovableItemIdentifiers(_ toolbar: NSToolbar) -> Set<NSToolbarItem.Identifier> {
        Set(toolbarDefaultItemIdentifiers(toolbar))
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = Hub.Section.allCases.first(where: { $0.itemID == id }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        item.target = self
        item.action = #selector(navigate(_:))
        return item
    }

    @objc private func navigate(_ sender: NSToolbarItem) {
        if let pane = Hub.Section.allCases.first(where: { $0.itemID == sender.itemIdentifier }) {
            hub.section = pane
        }
    }
}

private extension Hub.Section {
    var itemID: NSToolbarItem.Identifier { .init("VoiceSettings." + rawValue) }

    var symbol: String {
        switch self {
        case .device: "mic"
        case .shortcuts: "keyboard"
        case .practice: "hand.tap"
        }
    }
}
