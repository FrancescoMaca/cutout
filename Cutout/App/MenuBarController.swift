import AppKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let environment: AppEnvironment
    private let model: IslandModel
    private var statusItem: NSStatusItem?
    /// The lines add-ons put in the menu, between the separators after Lock.
    private var addonItems: [NSMenuItem] = []
    private let lockItem = NSMenuItem(title: "Lock Password Vault", action: nil, keyEquivalent: "")

    init(environment: AppEnvironment, model: IslandModel) {
        self.environment = environment
        self.model = model
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(
            systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Cutout"
        )

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(makeItem("Open Cutout", #selector(openIsland), key: ""))
        menu.addItem(makeItem("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(makeItem("Passwords…", #selector(openPasswords), key: ""))
        lockItem.target = self
        lockItem.action = #selector(lockVault)
        menu.addItem(lockItem)
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Cutout", #selector(quit), key: "q"))

        item.menu = menu
        statusItem = item
    }

    private func makeItem(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        lockItem.isHidden = environment.vault.phase != .unlocked
        updateAddonItems(in: menu)
    }

    /// What the installed add-ons ask to have in the menu, with each one's state as of now.
    private func updateAddonItems(in menu: NSMenu) {
        let addons = environment.addons
        let wanted = addons.contributions(to: AddonContribution.menuItem)

        // Rebuilt each time the menu opens, since add-ons come and go.
        let quitIndex = menu.items.firstIndex { $0.action == #selector(quit) } ?? menu.items.count
        for item in addonItems { menu.removeItem(item) }
        addonItems = wanted.map { contribution in
            let state = addons.settingsState(for: contribution.addonID)
            let item = NSMenuItem(title: contribution.title, action: #selector(addonItemChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = contribution
            item.isHidden = state["menu.\(contribution.contributionID).hidden"] as? Bool ?? false
            item.state = (state["menu.\(contribution.contributionID).checked"] as? Bool ?? false) ? .on : .off
            return item
        }
        var position = min(quitIndex, menu.items.count)
        for item in addonItems {
            menu.insertItem(item, at: position)
            position += 1
        }
        if !addonItems.isEmpty {
            let separator = NSMenuItem.separator()
            menu.insertItem(separator, at: position)
            addonItems.append(separator)
        }
    }

    @objc private func addonItemChosen(_ item: NSMenuItem) {
        guard let contribution = item.representedObject as? AddonManager.Contribution else { return }
        environment.addons.perform("menu.\(contribution.contributionID)", on: contribution.addonID)
    }

    @objc private func openIsland() {
        model.open()
    }

    @objc private func openSettings() {
        environment.openSettings()
    }

    @objc private func openPasswords() {
        environment.openVault()
    }

    @objc private func lockVault() {
        environment.vault.lock()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
