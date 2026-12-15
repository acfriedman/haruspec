import Foundation
import HaruspecCore
import HaruspecSeams

// Coverage says which inputs a campaign tried; it cannot say whether those inputs changed anything.
// A spec whose seams keep an op on its early-return path reads fully covered while most runs compare
// one constant answer, and an equivalence check is only as strong as the variety of answers it
// compares. The spread is measured on the baseline over the explored runs, never the golden run: the
// golden calls every op, so counting it would credit an op that no explored run reached.

/// What each declared op answered across a campaign's explored runs, measured on the baseline: how
/// varied its answers were, and which seam values or earlier ops held it on its most common one.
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
    /// starved whatever the op returns, unless the op's own arguments alone explain it.
    public static let dominanceWarning = 0.7

    /// The share from which an op reads as starved when an earlier op accounts for its dominant
    /// output: half.
    ///
    /// Op order is sampled rather than chosen, so a majority of calls that ran before the op they
    /// need is starvation the spec can fix with ``Amend/after(_:)``.
    public static let orderDominanceWarning = 0.5

    /// The ops whose answers are mostly one answer the spec could change; see
    /// ``OperationOutputs/isStarved``.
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
                if let causes = operation.causesPhrase {
                    lines.append("        always \(operation.dominantVerb) when \(causes)")
                }
                lines += operation.advice.map { "        → " + $0 }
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
            operation.dominanceSentence + (operation.causesPhrase.map { ", always when \($0)" } ?? "")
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
    /// The conditions that always led to ``dominant`` where the other values of the same condition did
    /// not, the ones behind the most calls first. Empty when no condition stands out.
    public let gates: [OutputGate]

    /// Whether the op gave one output often enough that the spec should change, and had an output to
    /// compare.
    ///
    /// Starved at ``OutputSpread/dominanceWarning`` unless every gate is one the spec chose (see
    /// ``OutputGate/isChosen(by:)``), since then the op answers what it was asked; starved from
    /// ``OutputSpread/orderDominanceWarning`` when an earlier op is among the gates.
    public var isStarved: Bool {
        guard calls > 0, distinct > 1 || dominantShape != .nothing else {
            return false
        }
        let causes = gates.filter { !$0.isChosen(by: label) }
        if dominantShare >= OutputSpread.dominanceWarning, gates.isEmpty || !causes.isEmpty {
            return true
        }
        return dominantShare >= OutputSpread.orderDominanceWarning && causes.contains(where: \.isOrder)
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

    /// The gates as the condition clause of a report line: `it read a=1 or b=2, or when add had not run
    /// before it`; `nil` when there are none.
    var causesPhrase: String? {
        let readings = gates.compactMap { gate -> String? in
            guard case let .reading(seam, value) = gate else { return nil }
            return "\(seam)=\(value)"
        }
        var clauses = readings.isEmpty ? [] : ["it read " + readings.joined(separator: " or ")]
        for gate in gates {
            switch gate {
            case let .opHadRun(op) where op == label: clauses.append("an earlier \(op) had already run")
            case let .opHadRun(op): clauses.append("\(op) had already run")
            case let .opHadNotRun(op, _) where op == label: clauses.append("it was the first \(op)")
            case let .opHadNotRun(op, _): clauses.append("\(op) had not run before it")
            case .reading: continue
            }
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: ", or when ")
    }

    /// What to change in the spec, one line per gate: the `.rarely(…)` that makes a reading behind the
    /// dominant answer rare, the `.repeating(1 ... n)` that puts a missing op into every run, or the
    /// ``Amend/after(_:)`` that orders the op after one that ran too late.
    var advice: [String] {
        let causes = gates.filter { !$0.isChosen(by: label) }
        var lines: [String] = []
        for gate in causes {
            switch gate {
            case let .opHadNotRun(op, missingFromRun: true):
                lines.append("\(op) was missing from most of those runs: count it from 1, .repeating(1 ... n) on \(op)")
            case let .opHadNotRun(op, missingFromRun: false):
                lines.append("order it after \(op) in most runs: .after(\"\(op)\") on \(label)")
            case let .opHadRun(op):
                lines.append("order \(op) after it in most runs: .after(\"\(label)\") on \(op)")
            case let .reading(seam, value):
                let others = distinct > 1 ? "the other answers" : "another answer"
                lines.append("make \(seam)=\(value) rare so more runs reach \(others): "
                    + ".rarely(\(Self.literal(value))) on its domain")
            }
        }
        if causes.isEmpty {
            lines.append("no seam it read and no earlier op accounts for it")
        }
        return lines
    }
}

extension OperationOutputs {
    /// Returns a gate's reported value as the Swift literal a `.rarely(…)` takes: a string the report
    /// prints bare gains its quotes.
    ///
    /// - Parameter rendered: A reading as the report prints it.
    /// - Returns: `rendered` unchanged when it is already quoted, `nil`, a Boolean, or a number; otherwise
    ///   `rendered` in quotes.
    static func literal(_ rendered: String) -> String {
        // The report prints a string bare only when it can't read as another kind of value.
        let readsAsItself = rendered.hasPrefix("\"") || ["nil", "true", "false"].contains(rendered)
            || Double(rendered) != nil
        return readsAsItself ? rendered : "\"\(rendered)\""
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

/// A condition under which an op always gave its dominant output, while the condition's other values
/// sometimes led elsewhere.
public enum OutputGate: Codable, Sendable, Equatable, CustomStringConvertible {
    /// The op read `value` from `seam`, rendered as a report prints it.
    case reading(seam: String, value: String)
    /// An op with this label had run earlier in the same run.
    case opHadRun(String)
    /// No op with this label had run earlier in the same run; `missingFromRun` when, in most of the
    /// calls the gate covers, the op was not in the run at all rather than later in it.
    case opHadNotRun(String, missingFromRun: Bool)

    /// The gate as a report names it: `seam=value`, or `after add` / `before any add`.
    public var description: String {
        switch self {
        case let .reading(seam, value): "\(seam)=\(value)"
        case let .opHadRun(op): "after \(op)"
        case let .opHadNotRun(op, _): "before any \(op)"
        }
    }

    /// Whether the gate is about op order rather than a seam reading.
    var isOrder: Bool {
        if case .reading = self {
            false
        } else {
            true
        }
    }

    /// Returns whether the gate is one the spec chose rather than starved: a reading of `op`'s own
    /// argument, or an earlier call of `op` itself.
    ///
    /// - Parameter op: The label of the op the gate was found for.
    /// - Returns: `true` for a reading of a seam named `<op>.<argument>`, or an order gate naming `op`;
    ///   `false` otherwise.
    func isChosen(by op: String) -> Bool {
        switch self {
        case let .reading(seam, _): seam.hasPrefix(op + ".")
        case let .opHadRun(other), let .opHadNotRun(other, _): other == op
        }
    }
}
