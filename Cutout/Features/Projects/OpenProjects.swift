//
//  OpenProjects.swift
//  Cutout
//
//  Which folders are in use right now. Nothing here needs an extension in the editor: it reads
//  the folders VS Code and its relatives say they have open, the folder every running program
//  is working in, and the document Xcode's windows are showing.
//

import AppKit
import Darwin

nonisolated enum OpenProjects {
    private static let editors = ["Code", "Code - Insiders", "Cursor", "VSCodium", "Windsurf"]

    static func current() -> Set<String> {
        var paths = workingDirectories()
        for editor in editors { paths.formUnion(editorFolders(editor)) }
        paths.formUnion(xcodeDocuments())
        return paths
    }

    /// True if one of the open paths is the project, is inside it, or is the folder of its group.
    static func isOpen(_ project: Project, in open: Set<String>) -> Bool {
        open.contains { path in
            path == project.path || path.hasPrefix(project.path + "/") || path == project.groupPath
        }
    }

    /// The folder each program on the Mac is working in. A terminal sitting in a project, a
    /// language server, a dev server and VS Code's own helpers all show up here.
    private static func workingDirectories() -> Set<String> {
        let own = getpid()
        var size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size + 32)
        size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var result = Set<String>()
        for pid in pids.prefix(Int(size) / MemoryLayout<pid_t>.size) where pid > 0 && pid != own {
            var info = proc_vnodepathinfo()
            let read = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size))
            guard read > 0 else { continue }
            let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if path.count > 1 { result.insert(path) }
        }
        return result
    }

    /// The folders in the editor's open windows, from the file it keeps them in.
    private static func editorFolders(_ editor: String) -> Set<String> {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(editor)/User/globalStorage/storage.json")
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let state = root["windowsState"] as? [String: Any] else { return [] }
        var windows = (state["openedWindows"] as? [[String: Any]]) ?? []
        if let last = state["lastActiveWindow"] as? [String: Any] { windows.append(last) }

        var result = Set<String>()
        for window in windows {
            if let folder = window["folder"] as? String, let path = URL(string: folder)?.path, folder.hasPrefix("file:") {
                result.insert(path)
            }
            // A .code-workspace file: the folder it sits in is the best guess.
            if let workspace = (window["workspaceIdentifier"] as? [String: Any])?["configURIPath"] as? String,
               workspace.hasPrefix("file:"), let path = URL(string: workspace)?.deletingLastPathComponent().path {
                result.insert(path)
            }
        }
        return result
    }

    /// The projects open in Xcode's windows. Needs the Accessibility permission.
    private static func xcodeDocuments() -> Set<String> {
        guard AXIsProcessTrusted() else { return [] }
        var result = Set<String>()
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dt.Xcode") {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
                  let list = windows as? [AXUIElement] else { continue }
            for window in list {
                var document: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &document) == .success,
                      let text = document as? String, let url = URL(string: text), url.isFileURL else { continue }
                var path = url.path
                // A .xcodeproj or .xcworkspace is a package inside the project's folder.
                if path.hasSuffix(".xcodeproj") || path.hasSuffix(".xcworkspace") {
                    path = (path as NSString).deletingLastPathComponent
                }
                result.insert(path)
            }
        }
        return result
    }
}
