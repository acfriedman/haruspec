import HaruspecCore
import HaruspecSeams

// An op argument's early-return values made rare, or its values weighted: the argument spellings of
// `SeamDomain.rarely` and `SeamDomain.weighted`, so `Amend.varying` takes them as a `Seam` does.

public extension ArgumentDomain {
    /// Returns this argument with `values` drawn rarely: together they take `share` of the random
    /// draws, and the golden run reads a value that is not rare.
    ///
    /// - Parameters:
    ///   - values: The rare values, each one this argument can take; `nil` names an optional's
    ///     missing value.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A copy of this argument over ``SeamDomain/rarely(_:share:)`` of its
    ///   domain.
    /// - Precondition: This argument is a scalar domain, and the values meet
    ///   ``SeamDomain/rarely(_:share:)``'s preconditions; a `.generated(_:)` model
    ///   traps.
    ///
    /// Make an early-return value rare so the code past the guard gets most of the draws, as in
    /// `Amend("checkout").varying("express", over: .bool.rarely(false))`.
    func rarely(_ values: RareValue..., share: Double = SeamDomain.rareShare) -> ArgumentDomain<T> {
        reshaped { $0.rarely(values, share: share) }
    }

    /// Returns a copy of this scalar argument over the domain `change` makes of its own, reading the
    /// new domain's golden value when nothing is swept or replayed.
    ///
    /// - Parameter change: Turns this argument's domain into the new one.
    /// - Returns: The argument over the changed domain, with its name and conversion.
    /// - Precondition: This argument is a scalar domain.
    private func reshaped(_ change: (SeamDomain) -> SeamDomain) -> ArgumentDomain<T> {
        guard case let .scalar(domain) = kind, let conversion else {
            preconditionFailure(
                "a .generated model's fields carry their own domains — make a field's value rare in its "
                    + "SeamGenerated factory, as in fields.bool(\"isMember\", rarely: false)"
            )
        }
        let changed = change(domain)
        let golden = changed.interiorValues.first { conversion.convert($0) != nil } ?? conversion.fallback
        return ArgumentDomain(domain: changed, name: name, fallback: golden, convert: conversion.convert)
    }
}

public extension ArgumentDomain where T == Int {
    /// Returns this integer argument with the integers in `band` drawn rarely.
    ///
    /// - Parameters:
    ///   - band: The rare integers, such as `0 ... 2`.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A copy of this argument with `band` rare.
    /// - Precondition: This argument is an integer range that `band` overlaps without covering.
    func rarely(_ band: ClosedRange<Int>, share: Double = SeamDomain.rareShare) -> ArgumentDomain<Int> {
        reshaped { $0.rarely(band, share: share) }
    }

    /// Returns this integer argument with every integer up to and including `band`'s bound drawn
    /// rarely, as in `.rarely(...0)`.
    ///
    /// - Parameters:
    ///   - band: The rare integers, everything up to a bound.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A copy of this argument with `band` rare.
    /// - Precondition: This argument is an integer range that `band` overlaps without covering.
    func rarely(_ band: PartialRangeThrough<Int>, share: Double = SeamDomain.rareShare) -> ArgumentDomain<Int> {
        reshaped { $0.rarely(band, share: share) }
    }

    /// Returns this integer argument with every integer from `band`'s bound up drawn rarely, as in
    /// `.rarely(100...)`.
    ///
    /// - Parameters:
    ///   - band: The rare integers, everything from a bound.
    ///   - share: The fraction of random draws that land on a rare value, strictly between 0 and 1.
    /// - Returns: A copy of this argument with `band` rare.
    /// - Precondition: This argument is an integer range that `band` overlaps without covering.
    func rarely(_ band: PartialRangeFrom<Int>, share: Double = SeamDomain.rareShare) -> ArgumentDomain<Int> {
        reshaped { $0.rarely(band, share: share) }
    }

    /// Returns a named set of integers drawn in proportion to their weights.
    ///
    /// - Parameter weights: Each integer and its weight, in order; the heaviest is what the golden run
    ///   reads.
    /// - Returns: A scalar domain over ``SeamDomain/weighted(_:)``.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    static func weighted(_ weights: KeyValuePairs<Int, Double>) -> ArgumentDomain<Int> {
        let domain = SeamDomain.weighted(weights)
        return ArgumentDomain(domain: domain, fallback: domain.interiorValues[0], convert: CanonicalValue.asInt)
    }
}

public extension ArgumentDomain where T == Bool {
    /// Returns a flag drawn in proportion to its weights, as in `.weighted([true: 19, false: 1])`.
    ///
    /// - Parameter weights: Each truth value and its weight; the heavier is what the golden run reads.
    /// - Returns: A scalar domain over ``SeamDomain/weighted(_:)``.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    static func weighted(_ weights: KeyValuePairs<Bool, Double>) -> ArgumentDomain<Bool> {
        let domain = SeamDomain.weighted(weights)
        return ArgumentDomain(domain: domain, fallback: domain.interiorValues[0], convert: CanonicalValue.asBool)
    }
}

public extension ArgumentDomain where T == String {
    /// Returns a named set of strings drawn in proportion to their weights, as in
    /// `.weighted(["SAVE10": 5, "save10": 5, "NOPE": 1])`.
    ///
    /// - Parameter weights: Each string and its weight, in order; the heaviest is what the golden run
    ///   reads.
    /// - Returns: A scalar domain over ``SeamDomain/weighted(_:)``.
    /// - Precondition: At least one value, no value twice, and every weight positive.
    static func weighted(_ weights: KeyValuePairs<String, Double>) -> ArgumentDomain<String> {
        let domain = SeamDomain.weighted(weights)
        return ArgumentDomain(domain: domain, fallback: domain.interiorValues[0], convert: CanonicalValue.asString)
    }
}
