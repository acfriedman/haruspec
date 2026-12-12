import Foundation
import HaruspecCore
import HaruspecSeams

// Coverage says which inputs a campaign tried; it cannot say whether those inputs changed anything.
// A spec whose seams keep an op on its early-return path reads fully covered while most runs compare
// one constant answer, and an equivalence check is only as strong as the variety of answers it
// compares. The spread is measured on the baseline over the explored runs, never the golden run: the
// golden calls every op, so counting it would credit an op that no explored run reached.

/// What each declared op answered across a campaign's explored runs, measured on the baseline: how
/// varied its answers were, and which seam values held it on its most common one.
///
/// Varied answers suggest different paths ran but do not prove it; a planted bug is still the check
/// that a spec can fail. A projection that collapses rich results into coarse labels reads as low
/// spread even where nothing is starved.
public struct OutputSpread: Codable, Sendable, Equatable {
    /// How many explored runs the spread was measured over, the golden run excluded.
    public let exploredRuns: Int
    /// One entry per declared op, in declaration order.
    public let operations: [OperationOutputs]

    /// The share of an op's calls with one output from which the op reads as starved: seven in ten.
    ///
    /// An op whose answer is a Boolean can at best split its calls evenly, so a share this high is
    /// starved whatever the op returns.
    public static let dominanceWarning = 0.7

    /// The ops whose answers are mostly one answer: at least ``dominanceWarning`` of their calls
    /// produced the same output. An op that records no output at all is left out,
    /// since it has no answer to compare.
    public var starved: [OperationOutputs] {
        operations.filter(\.isStarved)
    }

    /// The ops that ran in the golden run and in no explored run, so nothing compared them.
    public var goldenOnly: [OperationOutputs] {
        operations.filter { $0.runs == 0 }
    }
}

// MARK: - Rendering

extension OutputSpread {
    /// The terminal report's lines: one per op, a starved op or one only the golden run called marked
    /// `⚠︎` and followed by the readings that held it and what to change.
    var reportLines: [String] {
        var lines = ["  outputs — what each op answered across \(exploredRuns) explored "
            + "run\(exploredRuns == 1 ? "" : "s") (golden run not counted):"]
        for operation in operations {
            let label = operation.label
            if operation.runs == 0 {
                lines.append("    ⚠︎ \(label) ran only in the golden run, in none of the \(exploredRuns) explored runs")
            } else if operation.isStarved {
                lines.append("    ⚠︎ " + operation.dominanceSentence)
                if !operation.gates.isEmpty {
                    let gates = operation.gates.joined(separator: " or ")
                    lines.append("        always \(operation.dominantVerb) when it read \(gates)")
                }
                let seams = operation.gates.isEmpty ? "the seams it reads" : "those seams"
                let others = operation.distinct > 1 ? "the other answers" : "another answer"
                lines.append("        → vary \(seams) so more runs reach \(others)")
            } else {
                let calls = "\(operation.calls) time\(operation.calls == 1 ? "" : "s")"
                lines.append("      \(label): \(operation.varietySentence) · "
                    + "called \(calls) in \(operation.runs) of \(exploredRuns) runs")
            }
        }
        return lines
    }

    /// The qualification block's entry: the ops to retune, or that none needs it.
    var summaryEntry: String {
        let starved = starved.map { operation in
            operation.dominanceSentence
                + (operation.gates.isEmpty ? "" : ", always when it read \(operation.gates.joined(separator: " or "))")
        }
        let goldenOnly = goldenOnly.map(\.label)
        guard !starved.isEmpty || !goldenOnly.isEmpty else {
            return "every op gave varied answers across \(exploredRuns) explored runs"
        }
        var parts = starved.map { "⚠︎ " + $0 }
        if !goldenOnly.isEmpty {
            parts.append("⚠︎ ran only in the golden run: " + goldenOnly.joined(separator: ", "))
        }
        return parts.joined(separator: "; ")
    }
}

/// One op's answers across the explored runs.
public struct OperationOutputs: Codable, Sendable, Equatable {
    public let label: String
    /// How many explored runs called the op at least once.
    public let runs: Int
    /// How many times the op was called across the explored runs.
    public let calls: Int
    /// How many different outputs those calls produced.
    public let distinct: Int
    /// The most common output, rendered for a report line; `no output` when the op recorded nothing.
    public let dominant: String
    /// What ``dominant`` is: a returned value, other recorded events, or nothing.
    public let dominantShape: OutputShape
    /// How many calls produced ``dominant``.
    public let dominantCalls: Int
    /// The share of calls that produced ``dominant``, from `0` through `1`; `0` when the op was never
    /// called.
    public let dominantShare: Double
    /// The seam readings that always led to ``dominant`` where other readings of the same seam did not,
    /// as `seam=value`, the ones behind the most calls first. Empty when no reading stands out.
    public let gates: [String]

    /// Whether the op answered at least ``OutputSpread/dominanceWarning`` of its calls with one output,
    /// and had an output to compare.
    public var isStarved: Bool {
        calls > 0 && dominantShare >= OutputSpread.dominanceWarning && (distinct > 1 || dominant != Self.noOutput)
    }

    /// How an op that recorded nothing under its calls reads.
    static let noOutput = "no output"

    /// How often the op gave its dominant output, and how many other answers it gave:
    /// `discount returned the value 0 in 30 of 40 calls (75%), and 9 other answers in the rest`.
    var dominanceSentence: String {
        let share = Int((dominantShare * 100).rounded())
        let often = dominantCalls == calls
            ? "in all \(calls) call\(calls == 1 ? "" : "s")"
            : "in \(dominantCalls) of \(calls) calls (\(share)%)"
        let others = distinct - 1
        let rest = others > 0 ? ", and \(others) other answer\(others == 1 ? "" : "s") in the rest" : ""
        return "\(label) \(dominantVerb) \(often)\(rest)"
    }

    /// How varied the op's answers were: `12 different answers, the most common (the value 0) in 31%
    /// of calls`.
    var varietySentence: String {
        guard distinct > 1 else {
            return "\(dominantVerb) in every call"
        }
        let share = Int((dominantShare * 100).rounded())
        return "\(distinct) different answers, the most common (\(dominantNoun)) in \(share)% of calls"
    }

    /// What the op did with its dominant output, as a verb phrase: `returned the value 0`.
    var dominantVerb: String {
        switch dominantShape {
        case .value: "returned the value \(dominant)"
        case .events: "produced the output \(dominant)"
        case .nothing: "recorded no output"
        }
    }

    /// The dominant output as a noun phrase: `the value 0`.
    var dominantNoun: String {
        switch dominantShape {
        case .value: "the value \(dominant)"
        case .events: "the output \(dominant)"
        case .nothing: "no output"
        }
    }
}

/// What an op's output consists of.
public enum OutputShape: String, Codable, Sendable {
    /// A return value and nothing else, which a report prints as the value.
    case value
    /// Recorded events, such as notifications and collaborator calls, with or without a return value.
    case events
    /// Nothing at all.
    case nothing
}

/// Accumulates the baseline's per-op answers run by run, then summarizes them as an ``OutputSpread``.
struct OutputTally {
    /// One call of an op: what it output, and the seam readings taken while it ran.
    private struct Call {
        let output: Output
        let readings: [String: CanonicalValue]
    }

    /// An op call's output: the full form that tells two outputs apart, the form a report prints, and
    /// what it consists of.
    private struct Output {
        let key: String
        let rendered: String
        let shape: OutputShape
    }

    private let comparison: Comparison
    private var runs = 0
    private var calls: [String: [Call]] = [:]
    private var runsByOp: [String: Int] = [:]

    /// Creates an empty tally for traces compared under `comparison`.
    ///
    /// - Parameter comparison: The comparison the campaign diffs under; an event it ignores is no
    ///   part of an output.
    init(comparison: Comparison) {
        self.comparison = comparison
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
        var outputs: [OpIdentity: [TraceEvent]] = [:]
        for event in events {
            if let op = event.op, isOutput(event) {
                outputs[op, default: []].append(event)
            }
        }
        var readings: [OpIdentity: [String: CanonicalValue]] = [:]
        for read in reads {
            guard let op = read.op, readings[op]?[read.seam] == nil else { continue }
            readings[op, default: [:]][read.seam] = read.value
        }
        for (position, label) in ordering.enumerated() {
            let op = OpIdentity(label: label, position: position)
            calls[label, default: []].append(
                Call(output: Self.output(of: outputs[op] ?? []), readings: readings[op] ?? [:])
            )
        }
        for label in Set(ordering) {
            runsByOp[label, default: 0] += 1
        }
    }

    /// Whether `event` is part of what an op answered, rather than what it was asked or how long it
    /// took.
    ///
    /// - Parameter event: An event recorded under an op.
    /// - Returns: `false` for a call (its payload is the op's arguments), a timing, a void return, a
    ///   collaborator's return (a seam answer, which is input), and the structural tier where the
    ///   comparison ignores it; `true` otherwise.
    private func isOutput(_ event: TraceEvent) -> Bool {
        if event.tier == .structural, comparison.structuralComparison == .ignored {
            return false
        }
        switch event.kind {
        case .call, .signpost:
            return false
        case .ret:
            // A void return says only that the op returned.
            return event.depth == 0 && event.payload != nil
        default:
            return true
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
                summary(of: label, calls: calls[label] ?? [], runs: runsByOp[label] ?? 0)
            }
        )
    }

    /// Returns one op's entry.
    ///
    /// - Parameters:
    ///   - label: The op's label.
    ///   - calls: Every call of the op across the explored runs.
    ///   - runs: How many explored runs called the op.
    /// - Returns: The op's counts, its dominant output and share, and the readings that gate it.
    private func summary(of label: String, calls: [Call], runs: Int) -> OperationOutputs {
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
            gates: dominant.map { Self.gates(of: calls, dominant: $0.key) } ?? []
        )
    }

    /// Returns the readings that held an op on its dominant output.
    ///
    /// - Parameters:
    ///   - calls: Every call of the op.
    ///   - dominant: The key of the op's dominant output.
    /// - Returns: Up to three `seam=value` readings, each read by at least two calls that all output
    ///   `dominant` while calls reading another value of the same seam did not always. The reading
    ///   behind the most dominant calls comes first, and each next one must account for dominant calls
    ///   the earlier ones do not, so a value that merely rode along with a gate is left out.
    private static func gates(of calls: [Call], dominant: String) -> [String] {
        var candidates: [(reading: String, calls: Set<Int>)] = []
        for seam in Set(calls.flatMap(\.readings.keys)).sorted() {
            let reading = calls.indices.filter { calls[$0].readings[seam] != nil }
            let byValue = Dictionary(grouping: reading) { calls[$0].readings[seam]!.canonicalString }
            guard byValue.count > 1 else { continue }
            for key in byValue.keys.sorted() {
                let group = byValue[key] ?? []
                guard group.count >= 2, group.allSatisfy({ calls[$0].output.key == dominant }) else { continue }
                let value = calls[group[0]].readings[seam]!
                let others = reading.filter { calls[$0].readings[seam] != value }
                guard others.contains(where: { calls[$0].output.key != dominant }) else { continue }
                candidates.append((reading: "\(seam)=\(SpecVerdict.render(value))", calls: Set(group)))
            }
        }
        var explained = Set<Int>()
        var gates: [String] = []
        while gates.count < 3 {
            var best: (reading: String, new: Set<Int>)?
            for candidate in candidates {
                let new = candidate.calls.subtracting(explained)
                if let current = best, new.count <= current.new.count {
                    continue
                }
                if !new.isEmpty {
                    best = (reading: candidate.reading, new: new)
                }
            }
            guard let best else { break }
            gates.append(best.reading)
            explained.formUnion(best.new)
        }
        return gates
    }
}
