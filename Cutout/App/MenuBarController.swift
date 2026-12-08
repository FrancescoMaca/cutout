import AppKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let environment: AppEnvironment
    private let model: IslandModel
    private var statusItem: NSStatusItem?
    private let pauseItem = NSMenuItem(title: "Pause clipboard history", action: nil, keyEquivalent: "")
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
        pauseItem.target = self
        pauseItem.action = #selector(toggleClipboardPause)
        menu.addItem(pauseItem)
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
        pauseItem.isHidden = !environment.settings.enableClipboard
        pauseItem.state = environment.clipboard.isPaused ? .on : .off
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

    @objc private func toggleClipboardPause() {
        environment.clipboard.isPaused.toggle()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
