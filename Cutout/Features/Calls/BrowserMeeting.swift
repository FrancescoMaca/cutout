import Foundation

/// A meeting site found among a browser's tabs.
nonisolated struct BrowserMeeting: Equatable, Sendable {
    nonisolated enum Service: Sendable {
        case googleMeet, zoom, webex, whereby, teams, slack, discord, whatsApp, messenger

        var name: String {
            switch self {
            case .googleMeet: return "Google Meet"
            case .zoom: return "Zoom"
            case .webex: return "Webex"
            case .whereby: return "Whereby"
            case .teams: return "Microsoft Teams"
            case .slack: return "Slack"
            case .discord: return "Discord"
            case .whatsApp: return "WhatsApp"
            case .messenger: return "Messenger"
            }
        }

        /// Lower wins. A link to one particular meeting says more than a chat site people leave open.
        var rank: Int {
            switch self {
            case .googleMeet: return 0
            case .zoom, .webex, .whereby: return 1
            case .teams: return 2
            case .slack, .discord: return 3
            case .whatsApp, .messenger: return 4
            }
        }

        /// The desktop app whose icon can stand in for the site, if it's installed.
        var appBundleIDs: [String] {
            switch self {
            case .zoom: return ["us.zoom.xos"]
            case .webex: return ["Cisco-Systems.Spark"]
            case .teams: return ["com.microsoft.teams2", "com.microsoft.teams"]
            case .slack: return ["com.tinyspeck.slackmacgap"]
            case .discord: return ["com.hnc.Discord"]
            case .whatsApp: return ["net.whatsapp.WhatsApp"]
            case .googleMeet, .whereby, .messenger: return []
            }
        }
    }

    let service: Service
    /// The meeting's name, when the tab title has one.
    let title: String?

    /// The most likely meeting among the tabs, or nil when none is a known meeting site.
    static func best(in tabs: [(url: String, title: String)]) -> BrowserMeeting? {
        tabs.compactMap { tab -> BrowserMeeting? in
            guard let service = service(for: tab.url) else { return nil }
            return BrowserMeeting(service: service, title: meetingTitle(tab.title, service: service))
        }
        .min { $0.service.rank < $1.service.rank }
    }

    static func service(for address: String) -> Service? {
        guard let components = URLComponents(string: address), components.scheme == "https",
              let host = components.host?.lowercased() else { return nil }
        let path = components.path.lowercased()

        func isHost(_ domain: String) -> Bool {
            host == domain || host.hasSuffix("." + domain)
        }

        if host == "meet.google.com" {
            // Meeting codes look like abc-defg-hij. The start page doesn't count.
            let isRoom = path.range(of: "^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$", options: .regularExpression) != nil
            return isRoom || path.hasPrefix("/lookup/") ? .googleMeet : nil
        }
        if isHost("zoom.us") { return path.hasPrefix("/wc/") ? .zoom : nil }
        if isHost("webex.com") {
            return path.contains("/meet") || path.contains("/wbxmjs/") ? .webex : nil
        }
        if isHost("whereby.com") { return path.count > 1 && host == "whereby.com" ? .whereby : nil }
        if isHost("teams.microsoft.com") || isHost("teams.live.com") || isHost("teams.cloud.microsoft") {
            return .teams
        }
        if host == "app.slack.com" { return .slack }
        if isHost("discord.com") { return path.hasPrefix("/channels/") ? .discord : nil }
        if host == "web.whatsapp.com" { return .whatsApp }
        if isHost("messenger.com") || (isHost("facebook.com") && path.hasPrefix("/groupcall")) { return .messenger }
        return nil
    }

    private static func meetingTitle(_ raw: String, service: Service) -> String? {
        // Chat sites put people's and channel names in their titles, which aren't meeting names.
        guard service == .googleMeet || service == .teams else { return nil }

        // Drop an unread count such as "(3) ".
        var title = raw.replacingOccurrences(of: "^\\([0-9]+\\)\\s*", with: "", options: .regularExpression)
        for prefix in ["Meet - ", "Meet – "] where title.hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count))
        }
        title = title.components(separatedBy: " | ").first ?? title
        title = title.trimmingCharacters(in: .whitespaces)

        // Teams names its tab after the section you're looking at, which says nothing about the call.
        let generic = ["", "meet", "google meet", "microsoft teams", "teams", "chat", "calendar",
                       "activity", "calls", "files", "communities"]
        if generic.contains(title.lowercased()) { return nil }
        // A bare meeting code isn't a name.
        if title.range(of: "^[a-z]{3}-[a-z]{4}-[a-z]{3}$", options: .regularExpression) != nil { return nil }
        return title
    }
}
