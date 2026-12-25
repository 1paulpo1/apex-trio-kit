/// Rounding to the nearest whole number, a half going up. Doses must be rounded, never cut:
/// 1.15 / 0.025 is 45.999... in a Double. A value the wire cannot carry, a NaN, an infinity or one
/// too large for a whole number, has none.
enum Rounding {

    static func nearest(_ value: Double) -> Int {
        Int((value + 0.5).rounded(.down))
    }

    /// Like `nearest`, nil when `value` is not a finite number that fits in a whole number.
    static func nearestChecked(_ value: Double) -> Int? {
        Int(exactly: (value + 0.5).rounded(.down))
    }
}

/// Division that rounds down, also below zero: -1 / 60 is -1, not 0.
func floorDiv(_ value: Int, _ by: Int) -> Int {
    let quotient = value / by
    return (value % by != 0 && (value < 0) != (by < 0)) ? quotient - 1 : quotient
}

/// The rest of `floorDiv`: never below zero for a divisor above zero.
func floorMod(_ value: Int, _ by: Int) -> Int {
    value - floorDiv(value, by) * by
}

/// A whole number as two digits, 7 as "07".
func twoDigits(_ value: Int) -> String {
    value < 10 && value >= 0 ? "0\(value)" : "\(value)"
}
