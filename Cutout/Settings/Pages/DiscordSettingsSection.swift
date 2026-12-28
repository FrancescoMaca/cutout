//
//  DiscordSettingsSection.swift
//  Cutout
//

import SwiftUI
import AppKit

/// Connects Cutout to the Discord app with an application the user makes for themselves.
struct DiscordSettingsSection: View {
    @ObservedObject var discord: DiscordManager

    @State var clientID = ""
    @State var clientSecret = ""
    @State private var showSteps = false

    private static let steps = [
        "Open the Discord Developer Portal, signed in with the same account as your Discord app, and choose New Application. Any name works, such as Cutout.",
        "On the OAuth2 page, add \(DiscordOAuth.redirectURI) under Redirects and save the changes.",
        "On that page, copy the Client ID. Choose Reset Secret to get the Client Secret, then copy it.",
        "Paste both here and choose Connect, then approve Cutout in the window Discord shows."
    ]

    private static let facts = [
        "Discord only lets an application use these controls if you made it or were added to it as a tester. That's why Cutout uses one of your own.",
        "Cutout talks to the Discord app on this Mac. It doesn't change Discord, add a bot to any server or read your messages.",
        "The Client Secret and sign-in token are kept in your Keychain. They're only sent to Discord.",
        "Camera and soundboard controls aren't in Discord's public documentation, so a Discord update could change or block them.",
        "Soundboard sounds from other servers may need Nitro."
    ]

    var body: some View {
        SettingsSection("Discord") {
            SettingsRow(SettingID.discordControls.title, detail: "Mute, deafen and leave a voice channel from the island.",
                        anchor: .discordControls) {
                HStack(spacing: 10) {
                    statusLabel
                    AppIconView(bundleIDs: ["com.hnc.Discord"], fallback: "bubble.left.and.bubble.right.fill",
                                color: Color(red: 0.35, green: 0.40, blue: 0.95), size: 28)
                }
            }

            if discord.isSetUp {
                connection
            } else {
                if case .failed(let message) = discord.status {
                    SettingsNoticeRow(message: message, isError: true)
                }
                entry
            }
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                if !discord.isSetUp {
                    SettingsFooter("One-time setup with your own free Discord app.")
                }
                SettingsAboutLink("About Discord Controls", points: Self.facts)
            }
        }
        .confirmationDialog("Disconnect Discord?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Disconnect and Delete Keys", role: .destructive) { discord.remove() }
        } message: {
            Text("This deletes the Client ID, Client Secret and sign-in from this Mac. You can set it up again later.")
        }
    }

    @ViewBuilder
    private var entry: some View {
        SettingsRowContainer {
            DisclosureGroup("How to set it up", isExpanded: $showSteps) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").monospacedDigit()
                            Text(step).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                    Button("Open the Developer Portal") {
                        if let url = URL(string: "https://discord.com/developers/applications") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                }
                .font(SettingsMetrics.detailFont)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            }
            .font(SettingsMetrics.labelFont)
        }

        SettingsRow("Client ID") {
            TextField("Client ID", text: $clientID)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .frame(width: 220)
        }

        SettingsRow("Client Secret") {
            SecureField("Client Secret", text: $clientSecret)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit(connect)
        }

        SettingsRow("Connect to Discord", detail: "Discord must be open.") {
            Button("Connect", action: connect)
                .mainSettingsButton()
                .controlSize(.small)
                .disabled(clientID.isEmpty || clientSecret.isEmpty)
        }
    }

    @State private var confirmingRemoval = false

    @ViewBuilder
    private var statusLabel: some View {
        switch discord.status {
        case .connected: SettingsStatusLabel(kind: .good, text: "Connected")
        case .connecting: SettingsStatusLabel(kind: .working, text: "Connecting")
        case .approving: SettingsStatusLabel(kind: .working, text: "Waiting for approval")
        case .waitingForDiscord: SettingsStatusLabel(kind: .warning, text: "Discord isn't open")
        case .needsApproval: SettingsStatusLabel(kind: .warning, text: "Needs approval")
        case .failed: SettingsStatusLabel(kind: .failure, text: "Failed")
        case .off, .notSetUp: SettingsStatusLabel(kind: .idle, text: "Not set up")
        }
    }

    private func connect() {
        guard !clientID.isEmpty, !clientSecret.isEmpty else { return }
        discord.setUp(clientID: clientID, clientSecret: clientSecret)
        // Once saved, the secret has no reason to stay in the window.
        if discord.isSetUp {
            clientID = ""
            clientSecret = ""
        }
    }

    @ViewBuilder
    private var connection: some View {
        switch discord.status {
        case .connected(let name):
            SettingsRow("Connected as \(name)",
                        detail: "Join a voice channel to use the controls.",
                        symbol: "checkmark.circle.fill") {
                HStack(spacing: 8) {
                    Button("Reconnect") { discord.reconnect() }
                    Button("Disconnect…", role: .destructive) { confirmingRemoval = true }
                }
            }
        case .connecting:
            progress("Connecting to Discord…")
        case .approving:
            progress("Approve Cutout in the window Discord is showing.")
        case .waitingForDiscord:
            progress("Waiting for the Discord app. Open it to continue.")
        case .needsApproval:
            SettingsPermissionRow(name: "Approval", status: .notGranted,
                                  message: "Have Discord open, then choose Connect.",
                                  actionTitle: "Connect", action: { discord.reconnect() })
        case .failed(let message):
            SettingsNoticeRow(message: message, isError: true)
            SettingsRow("Try Again") {
                Button("Connect") { discord.reconnect() }
                    .controlSize(.small)
            }
        case .off, .notSetUp:
            EmptyView()
        }
    }

    private func progress(_ message: String) -> some View {
        SettingsRowContainer {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(message)
                    .font(SettingsMetrics.detailFont)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
