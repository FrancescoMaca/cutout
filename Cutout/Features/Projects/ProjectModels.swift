//
//  ProjectModels.swift
//  Cutout
//
//  A development project as Cutout sees it: a folder with a manifest in it, perhaps one part of a
//  group such as a bot, a server and a website that belong together.
//

import Foundation

nonisolated struct Project: Codable, Identifiable, Hashable {
    var path: String
    /// What it does, such as "Discord bot" or "Website".
    var role: String
    /// The folder that holds the parts of a project made of several.
    var groupPath: String?

    var id: String { path }
    var folderName: String { (path as NSString).lastPathComponent }
    var groupName: String? { groupPath.map { ($0 as NSString).lastPathComponent } }
}

/// One folder that can be deleted and made again by a command.
nonisolated struct OffloadTarget: Codable, Hashable {
    /// Relative to the project.
    var folder: String
    /// Nil when the tools rebuild it by themselves, as with Rust's target folder.
    var command: String?
    /// What has to be installed for the command to work.
    var tool: String?
}

nonisolated struct OffloadRecord: Codable, Hashable {
    var date: Date
    var targets: [OffloadTarget]
    var bytes: Int64
}

/// What a project could give back, and why not when it can't.
nonisolated struct OffloadPlan {
    var targets: [OffloadTarget] = []
    var skipped: [String] = []
}
