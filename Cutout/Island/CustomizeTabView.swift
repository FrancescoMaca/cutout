import SwiftUI
import Combine

/// Choose which pages sit in the menu bar and in what order. Every page can be opened from here.
struct CustomizeTabView: View {
    let model: IslandModel
    @ObservedObject var settings: SettingsManager

    init(model: IslandModel) {
        self.model = model
        self.settings = model.environment.settings
    }

    /// Menu pages first, in menu order, then the rest.
    private var rows: [IslandTab] {
        let menu = settings.orderedMenu
        return menu + IslandTab.allCases.filter { $0 != .customize && !menu.contains($0) }
    }

    private var isMenuFull: Bool {
        settings.orderedMenu.count >= IslandTab.menuLimit
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(isMenuFull ? "Menu is full. Hide one to add another." : "Menu shortcuts")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                PanelChip(title: "Reset", isSelected: false) {
                    withAnimation(IslandModel.spring) { settings.resetMenu() }
                }
            }
            .padding(.horizontal, 4)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(rows) { tab in
                        row(tab)
                    }
                }
            }
            .panelScrollClip()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private func row(_ tab: IslandTab) -> some View {
        let menu = settings.orderedMenu
        let index = menu.firstIndex(of: tab)
        let isAvailable = settings.isAvailable(tab)

        return HStack(spacing: 4) {
            Button {
                model.select(tab)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: tab.symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 20)
                    Text(tab.title)
                        .font(.system(size: 12, weight: .medium))
                    if !isAvailable {
                        Text("Off in settings")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    Spacer(minLength: 4)
                }
                .foregroundStyle(.white.opacity(index != nil ? 1 : 0.55))
                .padding(.horizontal, 8)
                .frame(height: 30)
            }
            .buttonStyle(SubtleHoverButtonStyle())
            .disabled(!isAvailable)
            .help("Open \(tab.title)")

            if let index {
                PanelIconButton(symbolName: "chevron.up", label: "Move earlier") {
                    withAnimation(IslandModel.spring) { settings.moveInMenu(tab, by: -1) }
                }
                .disabled(index == 0)
                PanelIconButton(symbolName: "chevron.down", label: "Move later") {
                    withAnimation(IslandModel.spring) { settings.moveInMenu(tab, by: 1) }
                }
                .disabled(index == menu.count - 1)
            }

            if tab == .home {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.3))
                    .frame(width: 22, height: 22)
                    .help("Home always stays in the menu")
            } else {
                PanelIconButton(
                    symbolName: index != nil ? "minus.circle" : "plus.circle",
                    label: index != nil ? "Hide from menu" : "Add to menu"
                ) {
                    withAnimation(IslandModel.spring) { settings.toggleInMenu(tab) }
                }
                .disabled(index == nil && isMenuFull)
            }
        }
        .padding(.trailing, 6)
        .panelCard(cornerRadius: 10)
    }
}
