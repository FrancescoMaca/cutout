//
//  FanCurve.swift
//  Cutout
//

import Foundation

/// How fast the fans should run at each temperature: a smooth curve through a few points, level
/// beyond the first and last. It never goes above or below the two points it is between.
nonisolated struct FanCurve: Equatable, Codable, Sendable {
    nonisolated struct Point: Equatable, Codable, Sendable {
        /// Degrees Celsius.
        var temperature: Double
        /// From 0, stopped, to 1, the fan's fastest. Fans can differ in how fast that is.
        var speed: Double
    }

    static let temperatures: ClosedRange<Double> = 20...100
    static let pointCounts = 2...8
    static let standard = FanCurve(points: [
        Point(temperature: 40, speed: 0.2),
        Point(temperature: 60, speed: 0.35),
        Point(temperature: 75, speed: 0.65),
        Point(temperature: 88, speed: 1),
    ])

    /// Always in order of temperature.
    private(set) var points: [Point]

    /// False for something a damaged settings file might hold.
    var isValid: Bool {
        Self.pointCounts.contains(points.count)
            && points.allSatisfy { Self.temperatures.contains($0.temperature) && (0...1).contains($0.speed) }
            && zip(points, points.dropFirst()).allSatisfy { $0.temperature < $1.temperature }
    }

    func speed(at temperature: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 1 }
        if temperature <= first.temperature { return first.speed }
        guard let end = points.firstIndex(where: { temperature <= $0.temperature }) else { return last.speed }

        // A cubic from one point to the next, leaving and arriving at each point's slope.
        let low = points[end - 1]
        let high = points[end]
        let width = high.temperature - low.temperature
        let t = (temperature - low.temperature) / width
        let t2 = t * t
        let t3 = t2 * t
        let fromPoints = (2 * t3 - 3 * t2 + 1) * low.speed + (3 * t2 - 2 * t3) * high.speed
        let fromSlopes = (t3 - 2 * t2 + t) * slope(at: end - 1) + (t3 - t2) * slope(at: end)
        return min(max(fromPoints + width * fromSlopes, 0), 1)
    }

    /// How steeply the curve passes through a point. This is the Fritsch-Carlson method, which
    /// keeps the curve from overshooting. It is level at both ends, to meet the flat lines, and
    /// wherever the points change from rising to falling.
    private func slope(at index: Int) -> Double {
        guard index > 0, index < points.count - 1 else { return 0 }
        let before = points[index].temperature - points[index - 1].temperature
        let after = points[index + 1].temperature - points[index].temperature
        let into = (points[index].speed - points[index - 1].speed) / before
        let out = (points[index + 1].speed - points[index].speed) / after
        guard into * out > 0 else { return 0 }

        let first = 2 * after + before
        let second = after + 2 * before
        return (first + second) / (first / into + second / out)
    }

    /// Moves a point, keeping it between its neighbors.
    mutating func move(_ index: Int, temperature: Double, speed: Double) {
        guard points.indices.contains(index) else { return }
        let lowest = index > 0 ? points[index - 1].temperature + 1 : Self.temperatures.lowerBound
        let highest = index < points.count - 1
            ? points[index + 1].temperature - 1
            : Self.temperatures.upperBound
        points[index].temperature = min(max(temperature.rounded(), lowest), highest)
        points[index].speed = min(max((speed * 100).rounded() / 100, 0), 1)
    }

    /// Adds a point on the line, halfway across the widest gap. Returns where it went.
    mutating func addPoint() -> Int? {
        guard points.count < Self.pointCounts.upperBound else { return nil }
        let gaps = points.indices.dropLast().map { index in
            (index: index, width: points[index + 1].temperature - points[index].temperature)
        }
        guard let widest = gaps.max(by: { $0.width < $1.width }), widest.width >= 2 else { return nil }

        let temperature = (points[widest.index].temperature + widest.width / 2).rounded()
        let point = Point(temperature: temperature, speed: speed(at: temperature))
        points.insert(point, at: widest.index + 1)
        return widest.index + 1
    }

    mutating func removePoint(at index: Int) {
        guard points.count > Self.pointCounts.lowerBound, points.indices.contains(index) else { return }
        points.remove(at: index)
    }
}

/// What a fan curve can follow.
nonisolated enum FanSensor: String, CaseIterable, Identifiable, Sendable {
    case processor
    case processorHottest
    case graphics
    case graphicsHottest
    case battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .processor: return "CPU avg"
        case .processorHottest: return "CPU max"
        case .graphics: return "GPU avg"
        case .graphicsHottest: return "GPU max"
        case .battery: return "Battery"
        }
    }

    func temperature(in reading: CoolingReading) -> Double? {
        switch self {
        case .processor: return reading.cpuTemperature
        case .processorHottest: return reading.cpuHottest
        case .graphics: return reading.gpuTemperature
        case .graphicsHottest: return reading.gpuHottest
        case .battery: return reading.batteryTemperature
        }
    }
}
