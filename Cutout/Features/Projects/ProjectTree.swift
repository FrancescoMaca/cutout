//
//  ProjectTree.swift
//  Cutout
//
//  How projects are told apart on screen: a color for groups and one for projects, and an icon for each kind.
//

import AppKit
import SwiftUI

enum ProjectTree {
    static func color(hex: String) -> Color {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return .blue }
        return Color(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
                     blue: Double(value & 255) / 255)
    }

    static func hex(_ color: Color) -> String {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .systemBlue
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

extension Project {
    var symbol: String {
        switch role {
        case "Discord bot": return "bubble.left.and.bubble.right.fill"
        case "Server": return "server.rack"
        case "Website": return "globe"
        case "Browser extension": return "puzzlepiece.extension.fill"
        case "Desktop app", "Xcode app": return "macwindow"
        case "Mobile app", "Flutter app": return "iphone"
        case "Swift package": return "shippingbox.fill"
        case "Command-line tool": return "terminal.fill"
        case "Java or Android project": return "cube.fill"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }
}
