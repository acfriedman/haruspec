import Foundation
import HaruspecCore
import HaruspecSeams

/// Accumulates the baseline's per-op answers run by run, then summarizes them as an ``OutputSpread``.
struct OutputTally {
    /// One call of an op: what it output, the seam readings taken while it ran, and the ops that ran
    /// before it in the same run.
    private struct Call {
        let output: Output
        let readings: [String: CanonicalValue]
        let earlier: Set<String>
        let inRun: Set<String>
    }

    /// An op call's output: the full form that tells two outputs apart, the form a report prints, and
    /// what it consists of.
    private struct Output {
        let key: String
        let rendered: String
        let shape: OutputShape
    }

    /// A condition a gate can be found on: a seam the call read, or whether an op ran before it.
    private enum Condition: Hashable, Comparable {
        case seam(String)
        case earlier(String)
    }

    private let comparison: Comparison
    private let subject: String
    private var runs = 0
    private var calls: [String: [Call]] = [:]
    private var runsByOp: [String: Int] = [:]

    /// Creates an empty tally for one subject's traces compared under `comparison`.
    ///
    /// - Parameters:
    ///   - comparison: The comparison the campaign diffs under; an event it ignores is no part of an
    ///     output.
    ///   - subject: The trace label of the subject's boundary, such as `Cart`; only a return recorded
    ///     under `<subject>.` is the op's own answer, any other is a collaborator's.
    init(comparison: Comparison, subject: String) {
        self.comparison = comparison
        self.subject = subject
    }

    /// Adds one explored run from its comparison.
    ///
    /// - Parameters:
    ///   - run: The run's comparison, carrying the baseline's canonical events and the reads it took.
    ///   - ordering: The labels of the ops the run called, in call order, settle steps left out.
    mutating func observe(_ run: ProbeComparison, ordering: [String]) {
        observe(events: run.evidence.baseline, reads: run.reads, ordering: ordering)
    }

    /// Adds one explored run.
    ///
    /// - Parameters:
    ///   - events: The baseline's events of the run, canonicalized under the campaign's comparison.
    ///   - reads: The seam reads the run took, each with the op it was read under.
    ///   - ordering: The labels of the ops the run called, in call order, settle steps left out.
    mutating func observe(events: [TraceEvent], reads: [AttributedRead], ordering: [String]) {
        runs += 1
        var readings: [OpIdentity: [String: CanonicalValue]] = [:]
        for read in reads {
            guard let op = read.op, readings[op]?[read.seam] == nil else { continue }
            readings[op, default: [:]][read.seam] = read.value
        }
        var outputs: [OpIdentity: [TraceEvent]] = [:]
        for event in events {
            guard let op = event.op, isOutput(event), !isEcho(event, of: op, readings: readings[op] ?? [:]) else {
                continue
            }
            outputs[op, default: []].append(event)
        }
        for (position, label) in ordering.enumerated() {
            let op = OpIdentity(label: label, position: position)
            calls[label, default: []].append(Call(
                output: Self.output(of: outputs[op] ?? []),
                readings: readings[op] ?? [:],
                earlier: Set(ordering[..<position]),
                inRun: Set(ordering)
            ))
        }
        for label in Set(ordering) {
            runsByOp[label, default: 0] += 1
        }
    }

    /// Whether `event` is part of what an op answered, rather than what it was asked or how it was
    /// scheduled.
    ///
    /// - Parameter event: An event recorded under an op.
    /// - Returns: `false` for a call (its payload is the op's arguments), a timing or timer, a void
    ///   return, a return of anything but the subject (a collaborator's answer, which is input), and the
    ///   structural tier where the comparison ignores it; `true` otherwise.
    private func isOutput(_ event: TraceEvent) -> Bool {
        if event.tier == .structural, comparison.structuralComparison == .ignored {
            return false
        }
        switch event.kind {
        case .call, .signpost, .timer:
            return false
        case .ret:
            // Work an op hands to another queue starts again at depth zero, so the label, not the
            // depth, is what tells the subject's return from a collaborator's.
            return event.depth == 0 && event.payload != nil && event.label.hasPrefix(subject + ".")
        default:
            return true
        }
    }

    /// Whether `event` only echoes an argument back: the op's namesake property holding the value the
    /// op was just given.
    ///
    /// - Parameters:
    ///   - event: An output event recorded under `op`.
    ///   - op: The op call the event was recorded under.
    ///   - readings: The seam readings taken during that call.
    /// - Returns: `true` for a state change or snapshot of `<subject>.<op>` whose value equals one of
    ///   the op's own argument readings; `false` otherwise.
    private func isEcho(_ event: TraceEvent, of op: OpIdentity, readings: [String: CanonicalValue]) -> Bool {
        guard event.kind == .stateChange || event.kind == .snapshot,
              event.label == "\(subject).\(op.label)",
              let payload = event.payload?.canonicalString
        else {
            return false
        }
        return readings.contains { seam, value in
            seam.hasPrefix(op.label + ".") && value.canonicalString == payload
        }
    }

    /// Returns the output of one op call.
    ///
    /// - Parameter events: The output events the call recorded, in order.
    /// - Returns: A key that tells two outputs apart, and a short rendering: a lone return's value, or
    ///   each event joined by ` · `, cut at 60 characters; ``OperationOutputs/noOutput`` for none.
    ///
    /// A collaborator call counts by its label alone: its arguments mostly carry the op's own inputs
    /// through, and counting them would read an op that answers one constant as varied.
    private static func output(of events: [TraceEvent]) -> Output {
        guard !events.isEmpty else {
            return Output(key: "", rendered: OperationOutputs.noOutput, shape: .nothing)
        }
        let parts = events.map { event -> String in
            let payload = event.payload.map { " " + SpecVerdict.render($0) } ?? ""
            switch event.kind {
            case .effect: return "\(event.label)(…)"
            case .ret: return "\(event.label) →\(payload)"
            default: return event.label + payload
            }
        }
        let key = events.map { event in
            let payload = event.kind == .effect ? "" : event.payload?.canonicalString ?? ""
            return "\(event.kind.rawValue)|\(event.label)|\(payload)"
        }
        .joined(separator: "\n")
        var rendered = parts.joined(separator: " · ")
        var shape = OutputShape.events
        if events.count == 1, events[0].kind == .ret, let value = events[0].payload {
            rendered = SpecVerdict.render(value)
            shape = .value
        }
        if rendered.count > 60 {
            rendered = String(rendered.prefix(59)) + "…"
        }
        return Output(key: key, rendered: rendered, shape: shape)
    }

    /// Returns the spread over every run observed so far.
    ///
    /// - Parameter declared: The labels of the spec's declared ops, in declaration order.
    /// - Returns: One entry per declared op, an op no explored run called reading zero runs and calls.
    func spread(declared: [String]) -> OutputSpread {
        OutputSpread(
            exploredRuns: runs,
            operations: declared.map { label in
                summary(of: label, calls: calls[label] ?? [], runs: runsByOp[label] ?? 0, declared: declared)
            }
        )
    }

    /// Returns one op's entry.
    ///
    /// - Parameters:
    ///   - label: The op's label.
    ///   - calls: Every call of the op across the explored runs.
    ///   - runs: How many explored runs called the op.
    ///   - declared: The labels of the spec's declared ops, each a candidate earlier-op gate.
    /// - Returns: The op's counts, its dominant output and share, and the conditions that gate it.
    private func summary(of label: String, calls: [Call], runs: Int, declared: [String]) -> OperationOutputs {
        let counts = Dictionary(grouping: calls, by: \.output.key)
        // Most common first; ties go to the alphabetically first key, so the pick is reproducible.
        let dominant = counts.max { left, right in
            left.value.count == right.value.count ? left.key > right.key : left.value.count < right.value.count
        }
        return OperationOutputs(
            label: label,
            runs: runs,
            calls: calls.count,
            distinct: counts.count,
            dominant: dominant?.value.first?.output.rendered ?? OperationOutputs.noOutput,
            dominantShape: dominant?.value.first?.output.shape ?? .nothing,
            dominantCalls: dominant?.value.count ?? 0,
            dominantShare: dominant.map { Double($0.value.count) / Double(calls.count) } ?? 0,
            gates: dominant.map { Self.gates(of: calls, dominant: $0.key, declared: declared) } ?? []
        )
    }

    /// Returns the conditions that held an op on its dominant output.
    ///
    /// - Parameters:
    ///   - calls: Every call of the op.
    ///   - dominant: The key of the op's dominant output.
    ///   - declared: The labels of the spec's declared ops.
    /// - Returns: Up to three gates, each a seam reading or an earlier op's presence or absence that at
    ///   least two calls met, all outputting `dominant`, while calls meeting another value of the same
    ///   condition did not always. The gate behind the most dominant calls comes first, and each next
    ///   one must account for dominant calls the earlier ones do not, so a value that merely rode along
    ///   with a gate is left out.
    private static func gates(of calls: [Call], dominant: String, declared: [String]) -> [OutputGate] {
        let conditions = Set(calls.flatMap(\.readings.keys)).map(Condition.seam) + declared.map(Condition.earlier)
        var candidates: [(gate: OutputGate, calls: Set<Int>)] = []
        for condition in conditions.sorted() {
            let meeting = calls.indices.filter { value(of: condition, in: calls[$0]) != nil }
            let byValue = Dictionary(grouping: meeting) { value(of: condition, in: calls[$0])! }
            guard byValue.count > 1 else { continue }
            for key in byValue.keys.sorted() {
                let group = byValue[key] ?? []
                guard group.count >= 2, group.allSatisfy({ calls[$0].output.key == dominant }) else { continue }
                let others = meeting.filter { value(of: condition, in: calls[$0]) != key }
                guard others.contains(where: { calls[$0].output.key != dominant }) else { continue }
                candidates.append((gate: gate(condition, met: group.map { calls[$0] }), calls: Set(group)))
            }
        }
        var explained = Set<Int>()
        var gates: [OutputGate] = []
        while gates.count < 3 {
            var best: (gate: OutputGate, new: Set<Int>)?
            for candidate in candidates {
                let new = candidate.calls.subtracting(explained)
                if let current = best, new.count <= current.new.count {
                    continue
                }
                if !new.isEmpty {
                    best = (gate: candidate.gate, new: new)
                }
            }
            guard let best else { break }
            gates.append(best.gate)
            explained.formUnion(best.new)
        }
        return gates
    }

    /// Returns the value `call` meets `condition` with, as a key that tells two values apart.
    ///
    /// - Parameters:
    ///   - condition: A seam or an earlier op.
    ///   - call: One call of the op.
    /// - Returns: The seam's canonical reading, `nil` when the call did not read it; or `true`/`false`
    ///   for whether the earlier op ran.
    private static func value(of condition: Condition, in call: Call) -> String? {
        switch condition {
        case let .seam(seam): call.readings[seam]?.canonicalString
        case let .earlier(op): call.earlier.contains(op) ? "true" : "false"
        }
    }

    /// Returns the gate a group of calls meets for `condition`.
    ///
    /// - Parameters:
    ///   - condition: A seam or an earlier op.
    ///   - group: The calls that met the condition with the gate's value; never empty.
    /// - Returns: The seam reading, rendered as a report prints it, or the earlier op's presence or
    ///   absence, marked missing from the run when most of `group` ran without the op at all.
    private static func gate(_ condition: Condition, met group: [Call]) -> OutputGate {
        switch condition {
        case let .seam(seam):
            return .reading(seam: seam, value: group[0].readings[seam].map(SpecVerdict.render) ?? "nil")
        case let .earlier(op):
            if group[0].earlier.contains(op) {
                return .opHadRun(op)
            }
            let missing = group.count { !$0.inRun.contains(op) }
            return .opHadNotRun(op, missingFromRun: missing * 2 > group.count)
        }
    }
}
