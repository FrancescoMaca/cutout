//
//  NetworkAudio.swift
//  Cutout
//
//  Sound to and from other machines. Nothing is shared until a stream is set up.
//

import Foundation

@MainActor
final class NetworkAudio {
    func peerName(_ id: String) -> String? { nil }
    func receiver(_ id: String) -> AudioPullSource? { nil }
    func shutDown() {}
}
