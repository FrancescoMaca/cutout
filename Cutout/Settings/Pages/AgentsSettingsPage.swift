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
                SettingsFooter("Hooks add a small script and edit the tool's config. View Config shows what changes.")
            }

            SettingsSection("Alerts") {
                SettingsToggle(.approvalSound, isOn: $settings.enableCodexApprovalAlertSound)
                SettingsToggle(.completionSound, isOn: $settings.enableCodexCompletedAlertSound)
                SettingsSlider(setting: .completionDuration, value: $settings.codexCompletedAlertDuration,
                               range: 1...6, step: 0.2,
                               text: String(format: "%.1f s", settings.codexCompletedAlertDuration))
            }
        }
    }
}

private struct ClaudeHookRow: View {
    @ObservedObject var manager: ClaudeHookIntegrationManager

    var body: some View {
        HookRow(setting: .claudeHook, symbol: "terminal", state: manager.installState,
                preview: manager.configPreview) { manager.install() }
            .onAppear { manager.refreshStatus() }
    }
}

private struct CodexHookRow: View {
    @ObservedObject var manager: CodexHookIntegrationManager

    var body: some View {
        HookRow(setting: .codexHook, symbol: "chevron.left.forwardslash.chevron.right",
                state: manager.installState, preview: manager.configPreview) { manager.install() }
            .onAppear { manager.refreshStatus() }
    }
}

private struct CursorHookRow: View {
    @ObservedObject var manager: CursorHookIntegrationManager

    var body: some View {
        HookRow(setting: .cursorHook, symbol: "cursorarrow", state: manager.installState,
                preview: manager.configPreview) { manager.install() }
            .onAppear { manager.refreshStatus() }
    }
}

private struct HookRow: View {
    let setting: SettingID
    let symbol: String
    let state: AgentHookInstallState
    let preview: String
    let install: () -> Void

    @State var showsPreview = false

    init(setting: SettingID, symbol: String, state: AgentHookInstallState, preview: String,
         install: @escaping () -> Void) {
        self.setting = setting
        self.symbol = symbol
        self.state = state
        self.preview = preview
        self.install = install
    }

    var body: some View {
        SettingsRow(setting.title, detail: statusText, symbol: symbol, anchor: setting) {
            HStack(spacing: 8) {
                Button("View Config") { showsPreview = true }
                    .accessibilityLabel("View \(setting.title) config")
                    .popover(isPresented: $showsPreview) {
                        ScrollView {
                            Text(preview)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        .frame(width: 520, height: 320)
                    }
                if isInstalled {
                    Button("Reinstall", action: install)
                        .accessibilityLabel("Reinstall \(setting.title) hook")
                } else {
                    Button("Install", action: install)
                        .mainSettingsButton()
                        .disabled(isInstalling)
                        .accessibilityLabel("Install \(setting.title) hook")
                }
            }
            .controlSize(.small)
        }
        if case .failed(let message) = state {
            SettingsNoticeRow(message: message, isError: true)
        }
    }

    private var isInstalled: Bool {
        if case .installed = state { return true }
        return false
    }

    private var isInstalling: Bool {
        if case .installing = state { return true }
        return false
    }

    private var statusText: String? {
        switch state {
        case .unknown: return nil
        case .installing: return "Installing…"
        case .installed: return "Hook installed"
        case .notInstalled: return "Hook not installed"
        case .failed: return "Installation failed"
        }
    }
}
