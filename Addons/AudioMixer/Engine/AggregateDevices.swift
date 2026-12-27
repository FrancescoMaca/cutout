//
//  AggregateDevices.swift
//  Cutout
//
//  Devices the person makes out of other devices: a multi-output that plays to several at once,
//  or an aggregate that merges channels. Core Audio drops them when Cutout quits, so they are
//  remembered here and made again at the next start.
//

import CoreAudio
import Foundation

struct AggregateSpec: Codable, Identifiable, Equatable {
    var id: String          // also its uid
    var name: String
    var members: [String]
    var main: String
    var stacked: Bool
    var drift = true
}

extension AudioEngine {
    private static var key: String { "audioAggregates" }

    func loadAggregates() -> [AggregateSpec] {
        guard let data = UserDefaults.standard.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([AggregateSpec].self, from: data)) ?? []
    }

    private func saveAggregates() {
        UserDefaults.standard.set(try? JSONEncoder().encode(aggregates), forKey: Self.key)
    }

    /// Made again at start, for the ones whose devices are all there.
    func restoreAggregates() {
        aggregates = loadAggregates()
        for spec in aggregates where AudioDevices.device(uid: spec.id) == nil {
            let present = spec.members.filter { AudioDevices.device(uid: $0) != nil }
            guard present.count == spec.members.count else { continue }
            _ = AudioDevices.createAggregate(name: spec.name, uid: spec.id, members: spec.members, main: spec.main, stacked: spec.stacked, driftCompensation: spec.drift)
        }
    }

    @discardableResult
    func createAggregate(name: String, members: [String], main: String? = nil, stacked: Bool, drift: Bool = true) -> Bool {
        guard members.count >= 1 else { return false }
        var spec = AggregateSpec(id: "audiomixer.aggregate." + UUID().uuidString, name: name, members: members, main: main ?? members[0], stacked: stacked)
        spec.drift = drift
        guard AudioDevices.createAggregate(name: spec.name, uid: spec.id, members: spec.members, main: spec.main, stacked: spec.stacked, driftCompensation: drift) != nil else {
            problems["note.aggregate"] = "The device couldn't be created. Check that every device in it is connected."
            return false
        }
        problems["note.aggregate"] = nil
        aggregates.append(spec)
        saveAggregates()
        refreshDevices()
        return true
    }

    func removeAggregate(_ id: String) {
        if let device = AudioDevices.device(uid: id) { AudioDevices.destroyAggregate(device) }
        aggregates.removeAll { $0.id == id }
        saveAggregates()
        refreshDevices()
    }

    func destroyAggregates() {
        for spec in aggregates { if let device = AudioDevices.device(uid: spec.id) { AudioDevices.destroyAggregate(device) } }
    }
}
