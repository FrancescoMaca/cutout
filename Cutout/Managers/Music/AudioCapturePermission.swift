//
//  AudioCapturePermission.swift
//  Cutout
//
//  macOS has no public way to ask about permission to record system audio, and without it a tap
//  hears silence. Muting an app on the strength of that would leave it silent, so this asks the
//  private TCC functions first.
//

import Foundation

nonisolated enum AudioCapturePermission {
    enum Status { case granted, denied, notAsked }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        // If a macOS update takes the function away, the tap itself still asks.
        guard let library, let symbol = dlsym(library, "TCCAccessPreflight") else { return .granted }
        switch unsafeBitCast(symbol, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .notAsked
        }
    }

    static func request(_ done: @escaping @Sendable (Bool) -> Void) {
        guard let library, let symbol = dlsym(library, "TCCAccessRequest") else { return done(true) }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { done($0) }
    }
}
