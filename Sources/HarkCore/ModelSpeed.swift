import Foundation

/// Recent latencies per model, measured on this Mac during real dictations,
/// so the model pickers can show what to expect here rather than only the
/// catalog's reference numbers.
public struct ModelSpeedLog: Codable, Equatable, Sendable {
    /// Seconds per run, newest last, keyed by model id.
    public private(set) var samples: [String: [Double]] = [:]
    public static let keep = 40

    public init() {}

    public mutating func record(_ seconds: Double, for model: String) {
        guard seconds > 0, seconds.isFinite else { return }
        var list = samples[model, default: []]
        list.append(seconds)
        if list.count > Self.keep { list.removeFirst(list.count - Self.keep) }
        samples[model] = list
    }

    public mutating func forget(_ model: String) { samples[model] = nil }

    /// Median seconds and sample count, or nil with fewer than `minimum` runs
    /// (the first run after a load includes one-off warm-up costs).
    public func median(for model: String, minimum: Int = 3) -> (seconds: Double, runs: Int)? {
        guard let list = samples[model], list.count >= minimum else { return nil }
        let sorted = list.sorted()
        return (sorted[sorted.count / 2], list.count)
    }
}
