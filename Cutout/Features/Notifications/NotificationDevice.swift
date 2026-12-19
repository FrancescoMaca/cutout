//
//  NotificationDevice.swift
//  Cutout
//

import Foundation

/// Tells iPhone notifications apart from the Mac's own.
///
/// macOS draws a small iPhone on the icon of a relayed notification. Accessibility can't see that
/// picture, so this looks for the wording that goes with it, such as "from iPhone". Only English
/// wording is recognised.
nonisolated enum NotificationDevice {
    /// "from iPhone", also with a few words in between, as in "from Sam's iPhone".
    private static let marker = #"\bfrom\b[^,\n]{0,40}\biPhone\b"#

    static func mentionsPhone(_ text: String) -> Bool {
        text.range(of: marker, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The banner's own words are taken out first, so a message that talks about
    /// something "from my iPhone" doesn't count.
    static func isFromPhone(labels: [String], messageTexts: [String]) -> Bool {
        // Longest first, so a short title can't break up a longer text that contains it.
        let texts = messageTexts.filter { !$0.isEmpty }.sorted { $0.count > $1.count }

        return labels.contains { label in
            let remainder = texts.reduce(label) { $0.replacingOccurrences(of: $1, with: "\n") }
            return mentionsPhone(remainder)
        }
    }

    /// iPhone banners wrap the name in invisible direction marks, which would keep it from
    /// matching anything.
    static func clean(_ name: String) -> String {
        String(name.unicodeScalars.filter { $0.properties.generalCategory != .format })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The app's name leads the banner's spoken description, possibly next to the device wording.
    static func appName(fromDescription description: String) -> String {
        for part in description.components(separatedBy: ", ") {
            let name = part.replacingOccurrences(
                of: #"[\s,:·\-–—(]*"# + marker + #"\)?"#, with: "",
                options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespaces)
            // Some banners put the device after the name instead: "WhatsApp - iPhone".
            let app = name.replacingOccurrences(
                of: #"\s+[·\-–—]\s+[^·\-–—,]*\biPhone\b\)?$"#, with: "",
                options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespaces)
            if !app.isEmpty { return clean(app) }
            if !name.isEmpty { return clean(name) }
        }
        return ""
    }
}
