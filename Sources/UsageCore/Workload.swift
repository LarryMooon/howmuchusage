import Foundation

/// Whether the computer has better things to do than draw cats smoothly.
/// Slow to change its mind, so a short burst of work does not show.
public struct Workload: Sendable {
    /// Share of all cores: busy from here on, and calm again below the other.
    public static let high = 0.7, low = 0.5
    /// Seconds it has to last.
    public static let patience = 15.0

    public private(set) var isBusy = false
    private var lasting = 0.0

    public init() {}

    /// `load` is 0...1 over the last `seconds`; `strained` means hot or saving
    /// power, which counts at once.
    public mutating func note(load: Double, strained: Bool, over seconds: Double) {
        if strained { isBusy = true; lasting = 0; return }
        guard isBusy ? load < Self.low : load >= Self.high else { lasting = 0; return }
        lasting += seconds
        if lasting >= Self.patience { isBusy.toggle(); lasting = 0 }
    }
}
