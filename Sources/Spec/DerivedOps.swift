import Foundation
import HaruspecCore
import HaruspecSeams

// The op list derived from the boundary protocol, so the mechanical two-thirds of an `.operations`
// block — method bindings and type-heuristic domains — stop being authored. `@Haruspec` on the
// protocol emits a `Derived<Proto>` catalog; a spec over the protocol adopts it by default, found
// through the stamp's forwarder, and the authored residue is only what a signature cannot state:
// semantic values ("SAVE10"), and structure (`.last()`).
//
// The collapse is only safe if it cannot manufacture a silent green, so it refuses where it cannot be
// honest. A `String` argument gets no default — random strings explore only the nothing-matches
// branch — and an unresolved argument traps when the spec is bound, naming the exact declaration
// to write. A domain the engine did supply is marked on the verdict ("derived default"), so a green
// from an all-derived spec says so.

/// A derived op catalog — what `@Haruspec` emits as a peer of the boundary protocol.
public protocol DerivedOperations {
    associatedtype System
    static var derivedOps: [DerivedOp<System>] { get }
    /// The derived construction — emitted when the protocol carries a pasted `init` requirement
    /// (the sibling forwarder's generated `resolving` initializer holds the wiring):
    /// builds the given conformer through the requirement and wraps it. `nil` when construction
    /// has to be authored.
    ///
    /// The conformer is a bare `Any.Type` because a spec generic over `any Proto` has no spelling
    /// for `any Proto.Type`; a type that does not conform traps naming the extension to write.
    static var derivedSystem: ((SeamContext, Any.Type) -> System)? { get }
    /// The boundary's observed properties, one per `var` requirement — the derivation's half of
    /// `.observes(_:)`. Empty when the protocol declares none.
    static var derivedProperties: [DerivedProperty<System>] { get }
}

public extension DerivedOperations {
    static var derivedSystem: ((SeamContext, Any.Type) -> System)? {
        nil
    }

    static var derivedProperties: [DerivedProperty<System>] {
        []
    }
}

/// One property derived from a protocol `var` requirement: its name, the fully qualified label its
/// writes carry (the stamp's label, as the forwarder records it), and the mechanical read-back the
/// end-state snapshot uses.
public struct DerivedProperty<S> {
    public let name: String
    public let label: String
    /// Async for the same reason ``Observed/read`` is: an actor port witnesses `{ get async }`.
    public let read: (S) async -> Any

    public init(_ name: String, label: String, read: @escaping (S) async -> Any) {
        self.name = name
        self.label = label
        self.read = read
    }
}

/// Carries a derived op's system across a global-actor hop (`@MainActor func display` driven from
/// a nonisolated op). Emitted by the catalog only for such requirements; the system is the conformer
/// the spec built for one capture, held by nothing else, so the handover cannot race.
public final class UncheckedHandOver<Value>: @unchecked Sendable {
    public let value: Value

    public init(_ value: Value) {
        self.value = value
    }
}

// MARK: - One derived argument

/// One argument of a derived op: its parameter name (the seam-key half and the amendment-matching
/// name), its source-spelled type, and — where the type admits an honest default — a resolution.
public struct DerivedArgument {
    /// How a resolved argument joins a spec: everything ``Op/declare(_:key:)`` needs, erased so mixed
    /// argument types travel in one list. Built from a typed `ArgumentDomain` and nothing else, so a
    /// derived argument and a hand-declared one are the same machinery by construction.
    struct Resolution {
        /// What this argument adds to the declared surface, given the op label and position.
        let contributions: (String, Int) -> [(seam: String, domain: SeamDomain)]
        /// The factory a `.generated` argument registers, `nil` for a scalar.
        let maker: (type: ObjectIdentifier, make: (SeamContext, String) -> Any)?
        /// Reads one generated value back, erased. `(seams, opLabel, position) -> value`.
        let read: (SeamContext, String, Int) -> Any
        /// Whether contributions are a generated model's type-scoped fields (merged fill-if-vacant)
        /// rather than an op-scoped scalar key (merged trap-on-collision).
        let isGenerated: Bool
        /// Makes this resolution's `.optional(_:)` twin, for an optional parameter; `nil` for a
        /// generated model, which has no optional form.
        let optionalized: (() -> Resolution)?
    }

    let name: String
    let typeName: String
    var resolution: Resolution?
    /// Whether the resolution is an engine default rather than authored — the qualification marker.
    /// A `.generated` model is authored (its `SeamGenerated` conformance is the declaration).
    var isDerivedDefault: Bool

    /// A wide integer parameter (`Int`, `Int64`, `Int32`, `Int16`, `NSInteger`), defaulted to the
    /// magnitude ladder over ``SpecDefaults/derivedIntSpan``.
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: The argument, its domain the magnitude ladder over ``SpecDefaults/derivedIntSpan``.
    public static func int(_ name: String) -> DerivedArgument {
        magnitudeInt(name, over: SpecDefaults.derivedIntSpan)
    }

    /// An `Int8` parameter — the same ladder, clipped to what the width can represent (the emitted
    /// `Int8(_:)` conversion traps on overflow, so the domain must not claim more).
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: The argument, its domain the magnitude ladder over ``SpecDefaults/derivedTinyIntSpan``.
    public static func int8(_ name: String) -> DerivedArgument {
        magnitudeInt(name, over: SpecDefaults.derivedTinyIntSpan)
    }

    /// An unsigned parameter (`UInt`, `UInt64`, `UInt32`, `UInt16`) — no negative side to ladder.
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: The argument, its domain the magnitude ladder over ``SpecDefaults/derivedUnsignedSpan``.
    public static func uint(_ name: String) -> DerivedArgument {
        magnitudeInt(name, over: SpecDefaults.derivedUnsignedSpan)
    }

    /// A `UInt8` parameter — unsigned and width-clipped.
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: The argument, its domain the magnitude ladder over
    ///   ``SpecDefaults/derivedUnsignedTinySpan``.
    public static func uint8(_ name: String) -> DerivedArgument {
        magnitudeInt(name, over: SpecDefaults.derivedUnsignedTinySpan)
    }

    private static func magnitudeInt(_ name: String, over span: ClosedRange<Int64>) -> DerivedArgument {
        // All widths read back as `Int` (the emitted conversion narrows), so one typeName — an
        // amendment's `.int(…)`/`.oneOf(Int)` domain replaces any width's default.
        let domain = ArgumentDomain<Int>(
            domain: .intMagnitudes(span),
            name: name,
            fallback: .int(0),
            convert: CanonicalValue.asInt
        )
        return DerivedArgument(name: name, typeName: "Int", resolution: domain.erased(), isDerivedDefault: true)
    }

    /// A `Double`-family parameter, defaulted to the fractional-through-thousands ladder.
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: The argument, its domain the magnitude ladder over ``SpecDefaults/derivedDoubleSpan``.
    public static func double(_ name: String) -> DerivedArgument {
        // Canonical golden value 0, not a span bound: the recorded path should read naturally.
        let domain = ArgumentDomain<Double>(
            domain: .doubleMagnitudes(SpecDefaults.derivedDoubleSpan),
            name: name,
            fallback: .double(0),
            convert: CanonicalValue.asDouble
        )
        return DerivedArgument(name: name, typeName: "Double", resolution: domain.erased(), isDerivedDefault: true)
    }

    /// A `Bool` parameter. Both values are boundary values, so the default is the whole domain.
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: The argument, its domain `false` and `true`.
    public static func bool(_ name: String) -> DerivedArgument {
        DerivedArgument(
            name: name,
            typeName: "Bool",
            resolution: ArgumentDomain<Bool>.bool().named(name).erased(),
            isDerivedDefault: true
        )
    }

    /// An optional parameter (`Int?`, `Bool?`, `String?`): `argument`'s domain with a missing value
    /// added, so "the argument is missing" is tried without a sentinel.
    ///
    /// - Parameter argument: The argument as its non-optional type would derive, such as `.int("start")`.
    /// - Returns: The argument typed `Optional<…>`, its domain ``SeamDomain/optional(_:)`` of
    ///   `argument`'s, still a derived default when `argument` was one, and still pending when
    ///   `argument` was.
    /// - Precondition: `argument` is not a `.generated` model; an optional model traps.
    public static func optional(_ argument: DerivedArgument) -> DerivedArgument {
        DerivedArgument(
            name: argument.name,
            typeName: "Optional<\(argument.typeName)>",
            resolution: argument.resolution.map { resolution in
                guard let optionalized = resolution.optionalized else {
                    preconditionFailure(
                        "'\(argument.name): \(argument.typeName)?' is a generated model, which has no optional form"
                    )
                }
                return optionalized()
            },
            isDerivedDefault: argument.isDerivedDefault
        )
    }

    /// A `String` parameter — deliberately pending. A string argument is where magic values live
    /// (a promo code, a status), and a random default would sweep only the nothing-matches branch:
    /// EQUIVALENT over a surface that never reached the interesting one.
    ///
    /// - Parameter name: The parameter's name as the signature spells it.
    /// - Returns: A pending argument, with no domain until an amendment declares one.
    ///
    /// Unresolved, it traps at spec construction naming the declaration to write.
    public static func string(_ name: String) -> DerivedArgument {
        DerivedArgument(name: name, typeName: "String", resolution: nil, isDerivedDefault: false)
    }

    /// A parameter no heuristic covers (a collection, a closure) — pending, resolvable only by
    /// overriding the whole op.
    ///
    /// - Parameters:
    ///   - name: The parameter's name as the signature spells it.
    ///   - type: The parameter's type as the source spells it, named in the trap.
    /// - Returns: A pending argument with no domain.
    public static func pending(_ name: String, type: String) -> DerivedArgument {
        DerivedArgument(name: name, typeName: type, resolution: nil, isDerivedDefault: false)
    }

    /// A model parameter, built by its own `SeamGenerated` factory — the factory is the authored
    /// declaration, so this is not a derived default.
    ///
    /// - Parameters:
    ///   - name: The parameter's name, the seam-key half and the amendment-matching name.
    ///   - type: The model's type.
    /// - Returns: The argument, its values built by the model's factory under its type-scoped keys.
    public static func generated<T: SeamGenerated>(
        _ name: String,
        _ type: T.Type
    ) -> DerivedArgument where T.Generated == T {
        DerivedArgument(
            name: name,
            typeName: "\(T.self)",
            resolution: ArgumentDomain<T>.generated(type).named(name).erased(),
            isDerivedDefault: false
        )
    }

    /// A model parameter whose type has no `SeamGenerated` factory, left pending so a catalog no spec
    /// drives still compiles. A spec that drives this op traps at construction naming the argument.
    ///
    /// - Parameters:
    ///   - name: The parameter's name, the seam-key half and the amendment-matching name.
    ///   - _: The parameter's type, named in the pending argument.
    /// - Returns: A pending argument, with no domain until an amendment declares one.
    ///
    /// Overload resolution prefers the `SeamGenerated` form whenever the conformance exists.
    public static func generated<T>(_ name: String, _: T.Type) -> DerivedArgument {
        pending(name, type: "\(T.self)")
    }
}

extension ArgumentDomain {
    var typeName: String {
        "\(T.self)"
    }

    /// Returns this domain erased for the derived-op pipeline. The domain must already carry the
    /// argument's final name — the synthesized key reads it.
    ///
    /// - Returns: The resolution a derived argument carries, reading and contributing exactly as this
    ///   domain does.
    func erased() -> DerivedArgument.Resolution {
        DerivedArgument.Resolution(
            contributions: { label, position in self.contributions(for: label, at: position) },
            maker: maker,
            read: { seams, label, position in self.read(seams, seam: self.key(for: label, at: position)) },
            isGenerated: maker != nil,
            optionalized: conversion == nil ? nil : { ArgumentDomain<T?>.optional(self).erased() }
        )
    }
}

extension ArgumentDomain where T == Bool {
    /// Returns the two-value domain a `Bool` argument defaults to. Categorical, so both values are edges.
    ///
    /// - Returns: An unnamed domain over `false` and `true`.
    static func bool() -> ArgumentDomain<Bool> {
        ArgumentDomain(domain: .bool, fallback: .bool(false), convert: CanonicalValue.asBool)
    }
}

// MARK: - One derived op

/// Ordering/repetition state shared by derived ops and `Amend` amendments — mirrors the `Op`
/// modifiers it is later applied through.
struct OpStructure {
    var mustBeLast = false
    var multiplicity: ClosedRange<Int>?
    var afters: [String] = []
    var gates: [String] = []
}

/// One op derived from a protocol requirement: the mechanical binding (label, arguments, call), with
/// its structure and any pending domains still open to amendment.
public struct DerivedOp<S> {
    public let label: String
    var arguments: [DerivedArgument]
    let action: (S, [Any]) async -> Void
    /// The actor the action's closure is isolated to; `nil` when it is nonisolated.
    let isolation: (any Actor)?
    var structure = OpStructure()

    public init(
        _ label: String,
        arguments: [DerivedArgument] = [],
        action: @escaping @isolated(any) (S, [Any]) async -> Void
    ) {
        precondition(
            Set(arguments.map(\.name)).count == arguments.count,
            "\(label) declares two arguments with the same name — they would share one seam track"
        )
        self.label = label
        self.arguments = arguments
        isolation = action.isolation
        self.action = action
    }

    /// The op-scoped keys whose domains the engine supplied — the qualification's "derived default"
    /// marker. Generated models and amended domains are authored, so they never appear here.
    var derivedDefaultKeys: [String] {
        arguments.filter(\.isDerivedDefault).map { "\(label).\($0.name)" }
    }

    /// Returns the runnable ``Op``, or traps naming the declaration a pending argument still needs.
    ///
    /// - Returns: The op with every argument's domain declared and this op's structure applied; with no
    ///   repetition amended and not run last, it repeats over ``SpecDefaults/derivedRepetition``.
    /// - Precondition: Every argument has a domain; a pending one traps with the `Amend(…).varying` or
    ///   replacement `Op` to write.
    func resolved() -> Op<S> {
        for argument in arguments where argument.resolution == nil {
            let values = argument.typeName.hasPrefix("Optional<") ? ".optional(.oneOf(…))" : ".oneOf(…)"
            preconditionFailure(
                "derived op '\(label)' has no domain for '\(argument.name): \(argument.typeName)' — "
                    + "a \(argument.typeName) has no honest default. Declare its values: "
                    + "Amend(\"\(label)\").varying(\"\(argument.name)\", over: \(values)) — "
                    + "or replace the op: Op(\"\(label)\", varying: …) { … }"
            )
        }
        let label = label
        let arguments = arguments
        let action = action
        var op = Op<S>(label) { system, seams in
            var values: [Any] = []
            for (position, argument) in arguments.enumerated() {
                values.append(argument.resolution!.read(seams, label, position))
            }
            await action(system, values)
        }
        op.isolation = isolation
        for (position, argument) in arguments.enumerated() {
            let resolution = argument.resolution!
            if resolution.isGenerated {
                op.generatedArgumentFields += resolution.contributions(label, position)
                if let maker = resolution.maker {
                    op.argumentMakers.append(maker)
                }
            } else {
                op.argumentDomains += resolution.contributions(label, position)
            }
        }
        if let multiplicity = structure.multiplicity {
            op = op.repeating(multiplicity)
        } else if !structure.mustBeLast {
            // The derived default: a modest *range*, because absence is what reaches the states a
            // fixed count never does (a checkout on an empty cart). `.last()` implies once.
            op = op.repeating(SpecDefaults.derivedRepetition)
        }
        for after in structure.afters {
            op = op.after(after)
        }
        for gate in structure.gates {
            op = op.requires(gate)
        }
        if structure.mustBeLast {
            op = op.last()
        }
        return op
    }
}

// MARK: - Amendments (the authored residue)

/// A domain supplied by a ``Amend/varying(_:over:)``, held until the match — the seam key uses the
/// *argument's* name, so erasure waits for it.
struct SuppliedDomain {
    /// The parameter this domain fills, as named in the protocol signature.
    let name: String
    let typeName: String
    let resolve: (String) -> DerivedArgument.Resolution
}

/// An amendment to one derived op: fill a pending domain, tighten a default, or add structure —
/// without re-authoring the binding the derivation already wrote. One modifier grammar throughout.
///
///     Amend("applyPromo").varying("code", over: .oneOf("SAVE10", "save10", "NOPE"))
///     Amend("checkout").last()
public struct Amend {
    let label: String
    var supplied: [SuppliedDomain] = []
    var structure = OpStructure()

    public init(_ label: String) {
        self.label = label
    }

    /// Varies `parameter` over `domain` — the parameter-first form of a domain declaration: the name
    /// is the join to the signature, so it anchors the call rather than trailing the domain.
    ///
    /// - Parameters:
    ///   - parameter: The argument's name as the protocol signature spells it.
    ///   - domain: The values to vary the argument over; unnamed, or named `parameter`.
    /// - Returns: A copy of this amendment that supplies `domain` for `parameter`.
    /// - Precondition: `domain` carries no other name; a `.named` that disagrees with `parameter` traps,
    ///   saying to drop the `.named`.
    public func varying(_ parameter: String, over domain: ArgumentDomain<some Any>) -> Amend {
        precondition(
            domain.name == nil || domain.name == parameter,
            "the domain is .named(\"\(domain.name ?? "")\") but applied to '\(parameter)' — "
                + "drop the .named; the parameter argument is the name"
        )
        var copy = self
        copy.supplied.append(
            SuppliedDomain(name: parameter, typeName: domain.typeName) { argumentName in
                domain.named(argumentName).erased()
            }
        )
        return copy
    }

    /// Requires this op to run last. Implies once — mirrors ``Op/last()``.
    ///
    /// - Returns: A copy of this amendment whose op runs last, and so once per sequence.
    public func last() -> Amend {
        var copy = self; copy.structure.mustBeLast = true; return copy
    }

    /// Exempts this op from ordering repetition, so it runs exactly once per sequence — mirrors
    /// ``Op/once()``.
    ///
    /// - Returns: A copy of this amendment whose op runs exactly once per sequence.
    public func once() -> Amend {
        repeating(1)
    }

    /// Applies exactly `count` times — mirrors ``Op/repeating(_:)``.
    ///
    /// - Parameter count: How many times the op applies in every sequence.
    /// - Returns: A copy of this amendment whose op applies exactly `count` times.
    public func repeating(_ count: Int) -> Amend {
        repeating(count ... count)
    }

    /// Applies between `range` times, varying per sequence — mirrors ``Op/repeating(_:)``.
    ///
    /// - Parameter range: The fewest and the most times the op applies in one sequence.
    /// - Returns: A copy of this amendment whose op applies a number of times within `range`, chosen
    ///   per sequence.
    public func repeating(_ range: ClosedRange<Int>) -> Amend {
        var copy = self; copy.structure.multiplicity = range; return copy
    }

    /// Asks for this op to run after `label`, a soft precondition — mirrors ``Op/after(_:)``.
    ///
    /// - Parameter label: The label of the op this one should follow.
    /// - Returns: A copy of this amendment whose op runs after `label` in most orderings, and before it
    ///   in the deliberate slice that tests the defensive path.
    public func after(_ label: String) -> Amend {
        var copy = self; copy.structure.afters.append(label); return copy
    }

    /// Forbids this op from running before `label`, a hard ordering gate — mirrors ``Op/requires(_:)``.
    ///
    /// - Parameter label: The label of the op that must run first.
    /// - Returns: A copy of this amendment whose op runs before `label` in no sampled ordering.
    public func requires(_ label: String) -> Amend {
        var copy = self; copy.structure.gates.append(label); return copy
    }
}

extension DerivedOp {
    /// Applies one amendment: matches each supplied domain to its argument by name, checks the types
    /// agree, and folds the structure in.
    ///
    /// - Parameter amendment: An amendment whose label names this op.
    /// - Returns: A copy of this op with the amendment's domains as authored (no longer derived defaults),
    ///   its repetition replacing this op's, and its ordering constraints added.
    /// - Precondition: Each supplied domain names an argument of this op and generates that argument's
    ///   type; an unknown name or a type mismatch traps.
    func amended(by amendment: Amend) -> DerivedOp<S> {
        var copy = self
        for supplied in amendment.supplied {
            guard let index = copy.arguments.firstIndex(where: { $0.name == supplied.name }) else {
                preconditionFailure(
                    "'\(label)' has no argument named '\(supplied.name)' — it declares "
                        + copy.arguments.map { "'\($0.name): \($0.typeName)'" }.joined(separator: ", ")
                )
            }
            let expected = copy.arguments[index].typeName
            precondition(
                expected == supplied.typeName,
                "'\(label).\(copy.arguments[index].name)' is \(expected); "
                    + "the declared domain generates \(supplied.typeName)"
                    + (expected == "Optional<\(supplied.typeName)>" ? " — wrap it: .optional(…)" : "")
            )
            copy.arguments[index].resolution = supplied.resolve(copy.arguments[index].name)
            copy.arguments[index].isDerivedDefault = false
        }
        if amendment.structure.mustBeLast {
            copy.structure.mustBeLast = true
        }
        if let multiplicity = amendment.structure.multiplicity {
            copy.structure.multiplicity = multiplicity
        }
        copy.structure.afters += amendment.structure.afters
        copy.structure.gates += amendment.structure.gates
        return copy
    }
}

// MARK: - The override block

/// One entry in a spec's amendment block: amend a derived op, or replace it wholesale
/// with an authored `Op` (the escape hatch for a binding the derivation cannot write).
public enum OperationOverride<S> {
    case amend(Amend)
    case replace(Op<S>)
}

@resultBuilder public enum OperationOverridesBuilder<S> {
    public static func buildExpression(_ amendment: Amend) -> OperationOverride<S> {
        .amend(amendment)
    }

    public static func buildExpression(_ operation: Op<S>) -> OperationOverride<S> {
        .replace(operation)
    }

    public static func buildBlock(_ overrides: OperationOverride<S>...) -> [OperationOverride<S>] {
        overrides
    }
}

// MARK: - Adoption

extension Spec {
    /// Returns the spec with its derivation settled: the ops derived from `S`'s stamp, amended by
    /// the init's block.
    ///
    /// - Returns: The settled spec.
    /// - Precondition: A spec with amendments is over a stamped protocol's existential.
    ///
    /// The one place a spec is bound, ``baselined(on:)``, settles it; a settled spec comes back
    /// unchanged, and authored ops stand in for the derived ones. Everything mechanical comes from the derivation: one
    /// op per requirement, bindings, and type-heuristic domains (marked "derived default" on the
    /// verdict). Ops keep protocol declaration order; an amendment naming no derived op traps, so a
    /// typo cannot silently add a second op.
    func settled() -> Spec<S> {
        guard !isSettled else {
            return self
        }
        var copy = self
        copy.isSettled = true
        guard let forwarder = StampedForwarderRegistry.forwarder(for: S.self) else {
            precondition(
                amendments.isEmpty,
                "spec '\(name)' amends derived ops, but \(S.self) carries no @Haruspec stamp to derive "
                    + "them from — stamp the protocol, or author the ops: .operations { … }"
            )
            return copy
        }
        copy.wrapCandidate = StampedForwarderRegistry.wrap(S.self, through: forwarder)
        return copy.deriving(from: forwarder.derivedCatalog)
    }

    /// Returns the spec adopting `D`'s ops, recovering the `D.System == S` the forwarder census
    /// cannot state statically.
    ///
    /// - Parameter from: The derived catalog the stamp's forwarder names.
    /// - Returns: The spec with the catalog adopted.
    /// - Precondition: The catalog derives this spec's system type; a mismatch traps as an engine bug.
    private func deriving<D: DerivedOperations>(from _: D.Type) -> Spec<S> {
        guard let spec = self as? Spec<D.System>, let derived = spec.adopting(D.self) as? Spec<S> else {
            preconditionFailure("\(D.self) derives \(D.System.self), not \(S.self) — file a bug")
        }
        return derived
    }

    /// Returns the spec adopting `D`'s construction, observed properties, and — unless the spec
    /// authored its own — ops, amended.
    ///
    /// - Parameter _: The derived catalog to adopt.
    /// - Returns: The spec with the catalog's construction and its observed properties added, skipping
    ///   any label the spec already observes; with the catalog's ops too unless the spec authored its own.
    private func adopting<D: DerivedOperations>(_: D.Type) -> Spec<S> where D.System == S {
        var copy = authorsOperations ? self : adoptingOps(of: D.self)
        copy.makeConformer = D.derivedSystem
        // The protocol's `var` requirements become observed properties, snapshot at every capture
        // boundary. An authored `.observes` of the same label already holds the slot.
        let authored = Set(observedProperties.map(\.label))
        copy.observedProperties += D.derivedProperties.filter { !authored.contains($0.label) }.map { property in
            Observed(property.label, property.read)
        }
        return copy
    }

    /// Returns the spec adopting `D`'s ops, with the amendments applied.
    ///
    /// - Parameter of: The derived catalog whose ops to adopt.
    /// - Returns: The spec over one op per derived op in catalog order, each amended or replaced, exploring
    ///   ordering and bounded by the derived defaults unless the spec set its own.
    /// - Precondition: Every amendment and replacement names a derived op, and no op is both replaced and
    ///   amended afterwards; either mistake traps.
    private func adoptingOps<D: DerivedOperations>(of _: D.Type) -> Spec<S> where D.System == S {
        var slots = D.derivedOps.map { Slot.derived($0) }
        let labels = D.derivedOps.map(\.label)
        for override in amendments {
            switch override {
            case let .amend(amendment):
                guard let index = labels.firstIndex(of: amendment.label) else {
                    preconditionFailure(unknownLabel(amendment.label, in: labels))
                }
                guard case let .derived(current) = slots[index] else {
                    preconditionFailure("'\(amendment.label)' was already replaced — amend or replace, not both")
                }
                slots[index] = .derived(current.amended(by: amendment))
            case let .replace(operation):
                guard let index = labels.firstIndex(of: operation.label) else {
                    preconditionFailure(unknownLabel(operation.label, in: labels))
                }
                slots[index] = .replaced(operation)
            }
        }
        var derivedDefaults: Set<String> = []
        let ops = slots.map { slot -> Op<S> in
            switch slot {
            case let .replaced(operation):
                return operation
            case let .derived(derived):
                derivedDefaults.formUnion(derived.derivedDefaultKeys)
                return derived.resolved()
            }
        }
        var copy = adopting(ops)
        copy.derivedDefaultSeams = derivedDefaults
        // Derived ops explore by default: ordering variation and a bounded budget are part of what
        // "derive it" means, so `.vary` becomes the override site rather than the on-switch. An
        // explicit `.vary` wins; authored ops keep the authored defaults.
        if !copy.exploreOrdering {
            copy.exploreOrdering = true
            copy.maxOrderings = SpecDefaults.derivedOrderingMax
        }
        if copy.explorationBudget == nil {
            copy.explorationBudget = SpecDefaults.derivedBudget
        }
        return copy
    }
}

private func unknownLabel(_ label: String, in labels: [String]) -> String {
    "'\(label)' matches no derived op — the derivation declares \(labels.joined(separator: ", ")). "
        + "An op the protocol doesn't declare means authoring every op in .operations"
}

private enum Slot<S> {
    case derived(DerivedOp<S>)
    case replaced(Op<S>)
}
