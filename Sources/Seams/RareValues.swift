import Foundation
import HaruspecCore

// Production code returns early: a flag off, a nil, a zero count, an unknown code. Drawn uniformly,
// every such guard halves the runs that reach the code after it, so two guards leave a quarter of a
// campaign for the path that matters and four leave a sixteenth. Naming the early-return values rare
// gives the rest of the domain most of the draws while the edge schedule still tries each rare value
// at least once, and the golden run reads a value that is not rare, so ordering-only runs walk the
// deep path too.

/// A value of a seam's domain, spelled as a literal: an integer, a string, a Boolean, a double, or
/// `nil` for an optional's missing value.
///
/// It exists so one ``SeamDomain/rarely(_:share:)`` spelling serves every domain: `.bool.rarely(false)`,
/// `.oneOf("SAVE10", "NOPE").rarely("NOPE")`, `.int(0 ... 12).rarely(0)`.
public struct RareValue: Sendable, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByNilLiteral {
    /// The value as a seam reading holds it.
    public let canonical: CanonicalValue

    /// Wraps a reading as it is recorded.
    ///
    /// - Parameter canonical: The reading, such as `.int(0)` or `.null`.
    public init(_ canonical: CanonicalValue) {
        self.canonical = canonical
    }

    /// Spells an integer reading.
    ///
    /// - Parameter value: The integer.
    public init(_ value: Int) {
        canonical = .int(Int64(value))
    }

    /// Spells a string reading.
    ///
    /// - Parameter value: The string.
    public init(_ value: String) {
        canonical = .string(value)
    }

    // swiftlucid:exempt literal-protocol requirement, documented by the protocol
    public init(integerLiteral value: Int64) {
        canonical = .int(value)
    }

    // swiftlucid:exempt literal-protocol requirement, documented by the protocol
    public init(stringLiteral value: String) {
        canonical = .string(value)
    }

    // swiftlucid:exempt literal-protocol requirement, documented by the protocol
    public init(booleanLiteral value: Bool) {
        canonical = .bool(value)
    }

    // swiftlucid:exempt literal-protocol requirement, documented by the protocol
    public init(floatLiteral value: Double) {
        canonical = .double(value)
    }

    // swiftlucid:exempt literal-protocol requirement, documented by the protocol
    public init(nilLiteral _: ()) {
        canonical = .null
    }
}

/// The values a ``SeamDomain/rare(_:_:share:)`` domain draws only rarely: named points, and integer
/// bands.
public struct RareValues: Sendable {
    /// Rare values named one by one.
    public let points: [CanonicalValue]
    /// Rare integer bands, already narrowed to the domain's own range.
    public let bands: [ClosedRange<Int64>]

    /// Returns whether `value` is rare.
    ///
    /// - Parameter value: A reading of the domain.
    /// - Returns: `true` when `value` equals a point or is an integer inside a band.
    func contains(_ value: CanonicalValue) -> Bool {
        if points.contains(value) {
            return true
        }
        guard case let .int(number) = value else { return false }
        return bands.contains { $0.contains(number) }
    }

    /// Draws one rare value, each point or band equally likely and a band's integers uniform.
    ///
    /// - Parameter rng: The generator to draw from, advanced by the draw.
    /// - Returns: A rare value.
    func sample(using rng: inout SplitMix64) -> CanonicalValue {
        let choice = Int(UInt64.random(in: 0 ..< UInt64(points.count + bands.count), using: &rng))
        if choice < points.count {
            return points[choice]
        }
        return .int(Int64.random(in: bands[choice - points.count], using: &rng))
    }

    /// The readings the edge schedule pins so each rare value is tried at least once: every point,
    /// and each band's ends.
    var edges: [CanonicalValue] {
        points + bands.flatMap { [CanonicalValue.int($0.lowerBound), .int($0.upperBound)] }
    }
}

/// One value of a ``SeamDomain/weightedValues(_:)`` domain, and how often it is drawn relative to
/// the others.
public struct WeightedValue: Sendable {
    /// The value as a seam reading holds it.
    public let value: CanonicalValue
    /// Its weight; the domain draws it in proportion to its share of the total.
    public let weight: Double
}

// MARK: - Declaring rare values

public extension SeamDomain {
    /// Returns this domain with `values` drawn rarely: together they take `share` of the random draws,
    /// and the rest of the domain takes the remainder.
    ///
    /// - Parameters:
    ///   - values: The rare values, each a member of this domain; `nil` names an optional's missing
    ///     value.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A ``rare(_:_:share:)`` domain over this one.
    /// - Precondition: At least one value is given, each is in this domain, not every value of a
    ///   categorical domain is rare, and `share` is strictly between 0 and 1.
    ///
    /// The edge schedule still tries each rare value at least once, and the golden run reads a value
    /// that is not rare.
    func rarely(_ values: RareValue..., share: Double = SeamDomain.rareShare) -> SeamDomain {
        rarely(values, share: share)
    }

    /// Returns this domain with `values` drawn rarely, as a list.
    ///
    /// - Parameters:
    ///   - values: The rare values, each a member of this domain.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A ``rare(_:_:share:)`` domain over this one.
    /// - Precondition: See ``rarely(_:share:)``.
    func rarely(_ values: [RareValue], share: Double = SeamDomain.rareShare) -> SeamDomain {
        precondition(!values.isEmpty, "rarely needs at least one value to make rare")
        return makingRare(RareValues(points: values.map(\.canonical), bands: []), share: share)
    }

    /// Returns this integer domain with the integers in `band` drawn rarely.
    ///
    /// - Parameters:
    ///   - band: The rare integers, such as `0 ... 2`.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A ``rare(_:_:share:)`` domain over this one.
    /// - Precondition: This domain is an integer range that `band` overlaps without covering, and
    ///   `share` is strictly between 0 and 1.
    func rarely(_ band: ClosedRange<Int>, share: Double = SeamDomain.rareShare) -> SeamDomain {
        rarely(band: Int64(band.lowerBound) ... Int64(band.upperBound), share: share)
    }

    /// Returns this integer domain with every integer up to and including `band`'s bound drawn rarely,
    /// as in `.rarely(...0)`.
    ///
    /// - Parameters:
    ///   - band: The rare integers, everything up to a bound.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A ``rare(_:_:share:)`` domain over this one.
    /// - Precondition: This domain is an integer range that `band` overlaps without covering, and
    ///   `share` is strictly between 0 and 1.
    func rarely(_ band: PartialRangeThrough<Int>, share: Double = SeamDomain.rareShare) -> SeamDomain {
        rarely(band: Int64.min ... Int64(band.upperBound), share: share)
    }

    /// Returns this integer domain with every integer from `band`'s bound up drawn rarely, as in
    /// `.rarely(100...)`.
    ///
    /// - Parameters:
    ///   - band: The rare integers, everything from a bound.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A ``rare(_:_:share:)`` domain over this one.
    /// - Precondition: This domain is an integer range that `band` overlaps without covering, and
    ///   `share` is strictly between 0 and 1.
    func rarely(_ band: PartialRangeFrom<Int>, share: Double = SeamDomain.rareShare) -> SeamDomain {
        rarely(band: Int64(band.lowerBound) ... Int64.max, share: share)
    }

    /// The share of random draws ``rarely(_:share:)`` gives the rare values together when none is
    /// given: one in twenty.
    static let rareShare = 0.05

    /// Returns a categorical domain whose values are drawn in proportion to their weights, for when
    /// "rare or not" is too coarse.
    ///
    /// - Parameter weights: Each value and its weight, in order; the first and last are the domain's
    ///   ends, and the heaviest is what the golden run reads.
    /// - Returns: A ``weightedValues(_:)`` domain.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    static func weighted(_ weights: KeyValuePairs<String, Double>) -> SeamDomain {
        weighted(weights.map { WeightedValue(value: .string($0.key), weight: $0.value) })
    }

    /// Returns a categorical integer domain whose values are drawn in proportion to their weights.
    ///
    /// - Parameter weights: Each value and its weight, in order; the first and last are the domain's
    ///   ends, and the heaviest is what the golden run reads.
    /// - Returns: A ``weightedValues(_:)`` domain.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    static func weighted(_ weights: KeyValuePairs<Int, Double>) -> SeamDomain {
        weighted(weights.map { WeightedValue(value: .int(Int64($0.key)), weight: $0.value) })
    }

    /// Returns a flag whose two values are drawn in proportion to their weights, as in
    /// `.weighted([true: 19, false: 1])`.
    ///
    /// - Parameter weights: Each truth value and its weight, in order.
    /// - Returns: A ``weightedValues(_:)`` domain.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    static func weighted(_ weights: KeyValuePairs<Bool, Double>) -> SeamDomain {
        weighted(weights.map { WeightedValue(value: .bool($0.key), weight: $0.value) })
    }
}

extension SeamDomain {
    /// Returns this integer domain with `band` drawn rarely.
    ///
    /// - Parameters:
    ///   - band: The rare integers, before narrowing to this domain.
    ///   - share: The fraction of random draws that land on a rare value.
    /// - Returns: The ``rare(_:_:share:)`` domain.
    /// - Precondition: This domain is an integer range that `band` overlaps without covering.
    private func rarely(band: ClosedRange<Int64>, share: Double) -> SeamDomain {
        guard let range = integerRange else {
            preconditionFailure("rarely(_:) with a range needs an integer domain, such as .int(0 ... 12)")
        }
        guard band.overlaps(range) else {
            preconditionFailure("rarely(\(band)) lies outside the domain's \(range)")
        }
        let narrowed = Swift.max(band.lowerBound, range.lowerBound) ... Swift.min(band.upperBound, range.upperBound)
        precondition(
            narrowed != range,
            "rarely(\(band)) covers the whole domain \(range), so no value is common"
        )
        return makingRare(RareValues(points: [], bands: [narrowed]), share: share)
    }

    /// The integer range this domain draws from, seen through an optional; `nil` for a domain that is
    /// not an integer range.
    private var integerRange: ClosedRange<Int64>? {
        switch self {
        case let .int(range), let .intMagnitudes(range): range
        case let .optional(wrapped), let .rare(wrapped, _, _): wrapped.integerRange
        default: nil
        }
    }

    /// Returns this domain with `rare` drawn rarely, after checking the declaration can mean what it
    /// says.
    ///
    /// - Parameters:
    ///   - rare: The rare values; bands are narrowed to this domain's integer range.
    ///   - share: The fraction of random draws that land on a rare value.
    /// - Returns: The ``rare(_:_:share:)`` domain.
    /// - Precondition: See ``rarely(_:share:)``.
    private func makingRare(_ rare: RareValues, share: Double) -> SeamDomain {
        precondition(
            share > 0 && share < 1,
            "rarely's share is the fraction of draws that are rare, strictly between 0 and 1; got \(share)"
        )
        for point in rare.points {
            precondition(
                contains(point),
                "rarely(\(point.canonicalString)) names a value this domain never draws — "
                    + "make rare only a value the domain declares"
            )
        }
        if case let .anyOf(values) = self {
            precondition(
                values.contains { !rare.contains($0) },
                "rarely makes every value of this domain rare, so none is common — leave one out, or use "
                    + ".weighted([...]) to give each value its own weight"
            )
        }
        return .rare(self, rare, share: share)
    }

    /// Returns whether this domain can draw `value`.
    ///
    /// - Parameter value: A reading.
    /// - Returns: `true` when `value` is in the range, among the named values, or the missing value of
    ///   an optional.
    func contains(_ value: CanonicalValue) -> Bool {
        switch (self, value) {
        case let (.int(range), .int(number)), let (.intMagnitudes(range), .int(number)):
            range.contains(number)
        case let (.double(range), .double(number)), let (.doubleMagnitudes(range), .double(number)):
            range.contains(number)
        case let (.anyOf(values), _):
            values.contains(value)
        case let (.weightedValues(weights), _):
            weights.contains { $0.value == value }
        case (.optional, .null):
            true
        case let (.optional(wrapped), _), let (.rare(wrapped, _, _), _):
            wrapped.contains(value)
        default:
            false
        }
    }

    /// Returns a categorical domain over `weights`, after checking it.
    ///
    /// - Parameter weights: Each value and its weight, in order.
    /// - Returns: The ``weightedValues(_:)`` domain.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    private static func weighted(_ weights: [WeightedValue]) -> SeamDomain {
        precondition(!weights.isEmpty, "weighted needs at least one value to vary over")
        precondition(
            weights.allSatisfy { $0.weight > 0 && $0.weight.isFinite },
            "weighted needs every weight positive — leave a value out rather than weighting it 0"
        )
        precondition(
            Set(weights.map(\.value.canonicalString)).count == weights.count,
            "weighted names a value twice"
        )
        return .weightedValues(weights)
    }
}
