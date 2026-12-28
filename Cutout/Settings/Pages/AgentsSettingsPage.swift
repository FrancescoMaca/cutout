import SwiftUI

struct AgentsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    let claude: ClaudeHookIntegrationManager
    let codex: CodexHookIntegrationManager
    let cursor: CursorHookIntegrationManager

    var body: some View {
        SettingsPage(SettingsCategory.agents.title) {
            SettingsSection("Integrations") {
                ClaudeHookRow(manager: claude)
                CodexHookRow(manager: codex)
                CursorHookRow(manager: cursor)
            } footer: {
                SettingsFooter("A hook is a small script plus a line in the tool's own config. Install shows exactly what will change first.")
            }

            SettingsPreviewStage(height: 100, label: "Preview of agent alerts") {
                HStack(spacing: 14) {
                    MockIsland(width: 190, height: 34, radius: 17) {
                        HStack(spacing: 6) {
                            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                            Text("Needs approval").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                    MockIsland(width: 170, height: 34, radius: 17) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("Task finished").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                }
                .padding(.top, 10)
            }

            SettingsSection("Approval Alerts") {
                SettingsToggle(.approvalSound, isOn: $settings.enableCodexApprovalAlertSound)
            } footer: {
                SettingsFooter("When an agent stops to ask for permission. The island stays until you answer.")
            }

            SettingsSection("Completion Alerts") {
                SettingsToggle(.completionSound, isOn: $settings.enableCodexCompletedAlertSound)
                SettingsValueRow(title: SettingID.completionDuration.title, setting: .completionDuration,
                                 value: $settings.codexCompletedAlertDuration, range: 1...6, step: 0.2, decimals: 1, unit: "s")
            }
        }
    }
}

private struct ClaudeHookRow: View {
    @ObservedObject var manager: ClaudeHookIntegrationManager

    var body: some View {
        HookRow(setting: .claudeHook, symbol: "terminal.fill", bundleIDs: ["com.anthropic.claudefordesktop"], state: manager.installState,
                preview: manager.configPreview) { manager.install() }
            .onAppear { manager.refreshStatus() }
    }
}

private struct CodexHookRow: View {
    @ObservedObject var manager: CodexHookIntegrationManager

    var body: some View {
        HookRow(setting: .codexHook, symbol: "chevron.left.forwardslash.chevron.right", bundleIDs: ["com.openai.codex"],
                state: manager.installState, preview: manager.configPreview) { manager.install() }
            .onAppear { manager.refreshStatus() }
    }
}

private struct CursorHookRow: View {
    @ObservedObject var manager: CursorHookIntegrationManager

    var body: some View {
        HookRow(setting: .cursorHook, symbol: "cursorarrow", bundleIDs: ["com.todesktop.230313mzl4w4u92"], state: manager.installState,
                preview: manager.configPreview) { manager.install() }
            .onAppear { manager.refreshStatus() }
    }
}

private struct HookRow: View {
    let setting: SettingID
    let symbol: String
    let bundleIDs: [String]
    let state: AgentHookInstallState
    let preview: String
    let install: () -> Void

    @State var showsPreview = false
    @State var confirmsInstall = false

    init(setting: SettingID, symbol: String, bundleIDs: [String], state: AgentHookInstallState, preview: String,
         install: @escaping () -> Void) {
        self.setting = setting
        self.symbol = symbol
        self.bundleIDs = bundleIDs
        self.state = state
        self.preview = preview
        self.install = install
    }

    var body: some View {
        SettingsRowContainer(anchor: setting) {
            HStack(spacing: 10) {
                AppIconView(bundleIDs: bundleIDs, fallback: symbol, color: Color(white: 0.28), size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(setting.title).font(SettingsMetrics.labelFont)
                    status
                }
                Spacer(minLength: 12)
                actions
            }
        }
        if case .failed(let message) = state {
            SettingsNoticeRow(message: message, isError: true)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch state {
        case .unknown: SettingsStatusLabel(kind: .idle, text: "Checking…")
        case .installing: SettingsStatusLabel(kind: .working, text: "Installing")
        case .installed: SettingsStatusLabel(kind: .good, text: "Hook installed")
        case .notInstalled: SettingsStatusLabel(kind: .idle, text: "Not installed")
        case .failed: SettingsStatusLabel(kind: .failure, text: "Installation failed")
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("View Config") { showsPreview = true }
                .accessibilityLabel("View \(setting.title) config")
                .popover(isPresented: $showsPreview) { configView(title: "Config", confirm: nil) }
            if isInstalled {
                Button("Repair") { confirmsInstall = true }
                    .help("Writes the hook again, in case something changed it")
                    .accessibilityLabel("Repair \(setting.title) hook")
            } else {
                Button(isInstalling ? "Installing…" : "Install") { confirmsInstall = true }
                    .mainSettingsButton()
                    .disabled(isInstalling)
                    .help(isInstalling ? "Installing now" : "Shows what will change first")
                    .accessibilityLabel("Install \(setting.title) hook")
            }
        }
        .controlSize(.small)
        .popover(isPresented: $confirmsInstall) {
            configView(title: isInstalled ? "Repair the hook?" : "Install the hook?", confirm: isInstalled ? "Repair" : "Install")
        }
    }

    /// The text the install writes, with the choice to go ahead when there is one.
    private func configView(title: String, confirm: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(SettingsMetrics.sectionTitleFont)
            if confirm != nil {
                Text("This adds a small script and changes \(setting.title)'s config as shown. Nothing else is touched.")
                    .font(SettingsMetrics.detailFont).foregroundStyle(.secondary)
            }
            ScrollView {
                Text(preview)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            .frame(height: 240)
            if let confirm {
                HStack {
                    Spacer()
                    Button("Cancel") { confirmsInstall = false }.keyboardShortcut(.cancelAction)
                    Button(confirm) { confirmsInstall = false; install() }
                        .mainSettingsButton().keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(14)
        .frame(width: 520)
    }

    private var isInstalled: Bool {
        if case .installed = state { return true }
        return false
    }

    private var isInstalling: Bool {
        if case .installing = state { return true }
        return false
    }
}
