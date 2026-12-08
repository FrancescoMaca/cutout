//
//  CoolingSensors.swift
//  Cutout
//

import Foundation

nonisolated struct FanReading: Equatable, Sendable {
    let index: Int
    /// Revolutions per minute. Zero while the fan is stopped.
    let speed: Double
    let minimum: Double
    let maximum: Double
}

nonisolated struct CoolingReading: Equatable, Sendable {
    /// Degrees Celsius, or nil if there's no sensor.
    var cpuTemperature: Double?
    var cpuHottest: Double?
    var gpuTemperature: Double?
    var gpuHottest: Double?
    var batteryTemperature: Double?
    var fans: [FanReading] = []
}

/// Fan speeds and temperatures, read off the main thread. Reading needs no special access, and
/// nothing here writes.
actor CoolingSensors {
    private var smc: SMC?
    private var sensors: TemperatureSensors?

    /// Nil if the controller can't be reached.
    func read() -> CoolingReading? {
        if smc == nil { smc = SMC() }
        guard let smc else { return nil }
        let sensors = self.sensors ?? TemperatureSensors(smc)
        self.sensors = sensors

        var reading = CoolingReading()
        let processor = TemperatureSensors.read(sensors.processor, smc)
        reading.cpuTemperature = processor?.average
        reading.cpuHottest = processor?.hottest
        let graphics = TemperatureSensors.read(sensors.graphics, smc)
        reading.gpuTemperature = graphics?.average
        reading.gpuHottest = graphics?.hottest
        reading.batteryTemperature = TemperatureSensors.read(sensors.battery, smc)?.average

        // A Mac without a fan reports none.
        let count = min(max(Int(smc.number("FNum") ?? 0), 0), 8)
        reading.fans = (0..<count).compactMap { index in
            guard let speed = smc.number("F\(index)Ac") else { return nil }
            return FanReading(index: index, speed: max(speed, 0),
                              minimum: smc.number("F\(index)Mn") ?? 0,
                              maximum: smc.number("F\(index)Mx") ?? 0)
        }
        return reading
    }
}
