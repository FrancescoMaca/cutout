//
//  AgentHookInstallState.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

enum AgentHookInstallState {
    case unknown
    case installing
    case installed
    case notInstalled
    case failed(String)
}
