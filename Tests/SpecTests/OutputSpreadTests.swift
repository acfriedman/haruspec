import Foundation
import HaruspecCore
import HaruspecMacros
import HaruspecSeams
@testable import HaruspecSpec
import HaruspecTrace
import XCTest

// Coverage measures only inputs, so a campaign could read EQUIVALENT while most runs compared one
// constant answer, and an op that ran only in the golden run still read covered (#42). The verdict
// now reports what each op answered across the explored runs, and which readings held it there.

/// The pricing collaborator: a discount needs both switches on.
@Haruspec
protocol PromoPricing: AnyObject {
    var promotionsEnabled: Bool { get }
    var isMember: Bool { get }
    func basePrice(sku: String) -> Int
}

/// The subject: a discount desk answering from the pricing collaborator.
@Haruspec
protocol DiscountDesk: AnyObject {
    func discount(sku: String) -> Int
}

private final class TruncatingDesk: DiscountDesk {
    private let pricing: PromoPricing
    init(pricing: PromoPricing) {
        self.pricing = pricing
    }

    func discount(sku: String) -> Int {
        let price = pricing.basePrice(sku: sku)
        let member = pricing.isMember
        guard pricing.promotionsEnabled, member else { return 0 }
        return price / 10
    }
}

final class OutputSpreadTests: XCTestCase {
    // MARK: - The issue's case

    func testAGatedOpReportsItsDominantAnswerAndTheReadingsThatHoldIt() async {
        let verdict = await deskSpec().verify(candidate: makeDesk)
        guard let discount = verdict.outputs?.operations.first(where: { $0.label == "discount" }) else {
            return XCTFail("the verdict measures every declared op\n\(verdict.report())")
        }

        XCTAssertEqual(verdict.verdict, .equivalent, verdict.report())
        XCTAssertEqual(discount.dominant, "0")
        XCTAssertGreaterThan(discount.distinct, 1)
        XCTAssertGreaterThan(discount.dominantShare, 0.5, "most runs compare the early return")
        XCTAssertTrue(discount.isStarved, discount.dominanceSentence)
        XCTAssertFalse(
            Set(discount.gates.map(\.description)).isDisjoint(with: [
                "PromoPricing.promotionsEnabled=false",
                "PromoPricing.isMember=false"
            ]),
            "a switch held off names itself as the gate: \(discount.gates)"
        )
        let report = verdict.report()
        XCTAssertTrue(report.contains("⚠︎ discount returned the value 0 in "), report)
        XCTAssertTrue(report.contains("always returned the value 0 when it read PromoPricing."), report)
        XCTAssertTrue(
            report.contains("→ make PromoPricing.") && report.contains("rare so more runs reach the other answers: "
                + ".rarely(false) on its domain"),
            report
        )
    }

    func testAReplayedPlanMeasuresTheSameSpreadOverItsExploredProbes() async {
        let spec = deskSpec()
        let plan = await spec.record()

        let verdict = await spec.verify(replaying: plan, replays: 1)

        XCTAssertEqual(verdict.outputs?.exploredRuns, plan.probes.count - 1, "the golden probe is left out")
        XCTAssertEqual(verdict.outputs?.operations.map(\.label), ["discount"])
    }

    // MARK: - What an output is

    func testArgumentsCollaboratorAnswersAndCallArgumentsAreInputsNotOutputs() {
        var tally = OutputTally(comparison: .strict, subject: "DiscountDesk")
        for sku in ["A", "B", "C"] {
            tally.observe(
                events: discountCall(sku: sku, price: Int64(sku.count * 10), answer: 0),
                reads: [],
                ordering: ["discount"]
            )
        }

        let discount = tally.spread(declared: ["discount"]).operations[0]

        XCTAssertEqual(discount.distinct, 1, "only the op's own return is its answer")
        XCTAssertEqual(discount.dominant, "0")
        XCTAssertEqual(discount.dominantShare, 1)
        XCTAssertTrue(discount.isStarved)
        XCTAssertEqual(discount.advice, ["no seam it read and no earlier op accounts for it"])
    }

    func testACollaboratorAnswerInHandedOffWorkIsStillInput() {
        var tally = OutputTally(comparison: .strict, subject: "DiscountDesk")
        for price: Int64 in [10, 20, 30] {
            // Work handed to another queue records the collaborator at depth 0.
            let handedOff = discountCall(sku: "A", price: price, answer: 0).map { event in
                var event = event; event.depth = 0; return event
            }
            tally.observe(events: handedOff, reads: [], ordering: ["discount"])
        }

        XCTAssertEqual(tally.spread(declared: ["discount"]).operations[0].distinct, 1)
    }

    func testAPropertyEchoingTheArgumentJustWrittenAndATimerAreNotAnswers() {
        var tally = OutputTally(comparison: .strict, subject: "Search")
        let op = OpIdentity(label: "query", position: 0)
        for term in ["mug", "MUG", "zzz"] {
            tally.observe(
                events: [
                    TraceEvent(seq: 0, kind: .stateChange, label: "Search.query", payload: .string(term), op: op),
                    TraceEvent(seq: 1, kind: .timer, label: "timer", payload: .int(300), op: op),
                    TraceEvent(seq: 2, kind: .snapshot, label: "Search.results", payload: .string("catalogue"), op: op)
                ],
                reads: [AttributedRead(seam: "query.0", value: .string(term), op: op)],
                ordering: ["query"]
            )
        }

        let query = tally.spread(declared: ["query"]).operations[0]

        XCTAssertEqual(query.distinct, 1, "three terms, one answer: the catalogue")
        XCTAssertEqual(query.dominant, "Search.results catalogue")
    }

    func testAnOpThatRecordsNothingIsNotStarved() {
        var tally = OutputTally(comparison: .strict, subject: "DiscountDesk")
        tally.observe(events: [], reads: [], ordering: ["reset"])

        let reset = tally.spread(declared: ["reset"]).operations[0]

        XCTAssertEqual(reset.dominant, "no output")
        XCTAssertFalse(reset.isStarved, "an op with nothing to compare has no answer to starve")
    }

    func testAVariedOpReadsAsOneQuietLine() {
        var tally = OutputTally(comparison: .strict, subject: "DiscountDesk")
        for answer: Int64 in [1, 2, 3, 1] {
            tally.observe(events: discountCall(sku: "A", price: 10, answer: answer), reads: [], ordering: ["discount"])
        }

        let spread = tally.spread(declared: ["discount"])

        XCTAssertEqual(
            spread.reportLines.last,
            "      discount: 3 different answers, the most common (the value 1) "
                + "in 50% of calls · called 4 times in 4 of 4 runs"
        )
        XCTAssertEqual(spread.summaryEntry, "every op gave varied answers across 4 explored runs")
    }

    // MARK: - Ops only the golden run called

    func testAnOpNoExploredRunCalledIsReportedAsGoldenOnly() {
        var tally = OutputTally(comparison: .strict, subject: "DiscountDesk")
        for _ in 0 ..< 3 {
            tally.observe(events: [], reads: [], ordering: ["add", "add"])
        }

        let spread = tally.spread(declared: ["add", "checkout"])

        XCTAssertEqual(spread.goldenOnly.map(\.label), ["checkout"])
        XCTAssertEqual(spread.operations[0].calls, 6)
        XCTAssertEqual(spread.operations[0].runs, 3)
        XCTAssertTrue(spread.reportLines
            .contains("    ⚠︎ checkout ran only in the golden run, in none of the 3 explored runs"))
        XCTAssertTrue(spread.summaryEntry.contains("ran only in the golden run: checkout"))
    }

    // MARK: - Gates

    func testAGateIsAReadingThatAlwaysLedToTheDominantAnswer() {
        var tally = OutputTally(comparison: .strict, subject: "DiscountDesk")
        // Each run reads (promotions enabled, member) and answers the discount.
        let runs: [(readings: [Bool], answer: Int64)] = [
            ([false, false], 0),
            ([false, true], 0),
            ([false, true], 0),
            ([true, false], 0),
            ([true, true], 5),
            ([true, true], 7),
            ([false, false], 0)
        ]
        for run in runs {
            let op = OpIdentity(label: "discount", position: 0)
            tally.observe(
                events: discountCall(sku: "A", price: 50, answer: run.answer),
                reads: [
                    AttributedRead(seam: "enabled", value: .bool(run.readings[0]), op: op),
                    AttributedRead(seam: "member", value: .bool(run.readings[1]), op: op)
                ],
                ordering: ["discount"]
            )
        }

        let discount = tally.spread(declared: ["discount"]).operations[0]

        XCTAssertEqual(
            discount.gates,
            [.reading(seam: "enabled", value: "false"), .reading(seam: "member", value: "false")],
            "the reading behind more calls first"
        )
        XCTAssertEqual(discount.distinct, 3)
        XCTAssertEqual(
            discount.dominanceSentence,
            "discount returned the value 0 in 5 of 7 calls (71%), and 2 other answers in the rest"
        )
    }

    func testAnEarlierOpTheCallNeededIsAGateFromHalfTheCalls() {
        var tally = OutputTally(comparison: .strict, subject: "Cart")
        let orderings = [["removeSku"], ["removeSku"], ["removeSku"], ["add", "removeSku"], ["add", "removeSku"]]
        for ordering in orderings {
            // A removal posts only when an earlier add put the SKU in the cart.
            let removal = OpIdentity(label: "removeSku", position: ordering.count - 1)
            let events = ordering.count == 2
                ? [TraceEvent(seq: 0, kind: .notification, label: "CartDidChange", op: removal)]
                : []
            tally.observe(events: events, reads: [], ordering: ordering)
        }

        let removeSku = tally.spread(declared: ["add", "removeSku"]).operations[1]

        XCTAssertEqual(removeSku.dominantShare, 0.6)
        XCTAssertEqual(removeSku.gates, [.opHadNotRun("add", missingFromRun: true)])
        XCTAssertTrue(removeSku.isStarved, "an earlier op explains the majority, so it is starved below 70%")
        XCTAssertEqual(removeSku.causesPhrase, "add had not run before it")
        XCTAssertEqual(
            removeSku.advice,
            ["add was missing from most of those runs: count it from 1, .repeating(1 ... n) on add"]
        )
    }

    func testAnEarlierOpThatRanLaterAsksForAfterAndTheOpsOwnRepeatIsNoCause() throws {
        var tally = OutputTally(comparison: .strict, subject: "Cart")
        // Each run removes, then adds; only a second removal after the add finds the SKU.
        let orderings = [
            ["removeSku", "add"],
            ["removeSku", "add"],
            ["removeSku", "add"],
            ["add", "removeSku"],
            ["add", "removeSku"]
        ]
        for ordering in orderings {
            let removal = try OpIdentity(label: "removeSku", position: XCTUnwrap(ordering.firstIndex(of: "removeSku")))
            let events = ordering[0] == "add"
                ? [TraceEvent(seq: 0, kind: .notification, label: "CartDidChange", op: removal)]
                : []
            tally.observe(events: events, reads: [], ordering: ordering)
        }

        let removeSku = tally.spread(declared: ["add", "removeSku"]).operations[1]

        XCTAssertEqual(removeSku.gates.first, .opHadNotRun("add", missingFromRun: false))
        XCTAssertEqual(removeSku.advice.first, "order it after add in most runs: .after(\"add\") on removeSku")
        XCTAssertTrue(OutputGate.opHadRun("removeSku").isChosen(by: "removeSku"))
    }

    func testADominantAnswerTheOpsOwnArgumentExplainsIsNotStarved() {
        var tally = OutputTally(comparison: .strict, subject: "Cart")
        let op = OpIdentity(label: "applyPromo", position: 0)
        for code in ["SAVE10", "SAVE10", "SAVE10", "SAVE10", "NOPE"] {
            tally.observe(
                events: [TraceEvent(
                    seq: 0,
                    kind: .ret,
                    label: "Cart.applyPromo",
                    payload: .bool(code == "SAVE10"),
                    op: op
                )],
                reads: [AttributedRead(seam: "applyPromo.code", value: .string(code), op: op)],
                ordering: ["applyPromo"]
            )
        }

        let applyPromo = tally.spread(declared: ["applyPromo"]).operations[0]

        XCTAssertEqual(applyPromo.dominantShare, 0.8)
        XCTAssertEqual(applyPromo.gates, [.reading(seam: "applyPromo.code", value: "SAVE10")])
        XCTAssertFalse(applyPromo.isStarved, "the op answers the argument the spec chose")
    }

    // MARK: - The artifact

    func testTheSpreadSurvivesTheVerdictArtifact() async throws {
        let verdict = await deskSpec().verify(candidate: makeDesk)

        let reloaded = try SpecVerdict(jsonData: verdict.jsonData())

        XCTAssertEqual(reloaded.outputs, verdict.outputs)
        XCTAssertNotNil(reloaded.outputs)
    }

    // MARK: - Helpers

    private func deskSpec(flags: SeamDomain = .bool) -> BaselinedSpec<DiscountDesk> {
        Spec<DiscountDesk>("outputs.desk") {
            Amend("discount").varying("sku", over: .oneOf("MUG", "BEANS")).repeating(1)
        }
        .vary {
            Ordering(max: 1)
            Budget(runs: 40)
            Seam("PromoPricing.promotionsEnabled", flags)
            Seam("PromoPricing.isMember", flags)
            Seam("PromoPricing.basePrice", .int(10 ... 200))
        }
        .baselined(on: makeDesk)
    }

    private func makeDesk(_ context: SeamContext) -> DiscountDesk {
        TruncatingDesk(pricing: context.double(DoublePromoPricing.self))
    }

    /// Returns one `discount` call as a forwarder records it: the op's call and return at depth 0, and
    /// the collaborator's call and answer one level down.
    ///
    /// - Parameters:
    ///   - sku: The op's argument, which the collaborator call carries through.
    ///   - price: The collaborator's answer.
    ///   - answer: The op's return value.
    /// - Returns: The four events, all under the op's first call.
    private func discountCall(sku: String, price: Int64, answer: Int64) -> [TraceEvent] {
        let op = OpIdentity(label: "discount", position: 0)
        return [
            TraceEvent(
                seq: 0,
                kind: .call,
                label: "DiscountDesk.discount",
                payload: .object(["sku": .string(sku)]),
                op: op
            ),
            TraceEvent(
                seq: 1,
                kind: .call,
                label: "PromoPricing.basePrice",
                payload: .object(["sku": .string(sku)]),
                depth: 1,
                op: op
            ),
            TraceEvent(seq: 2, kind: .ret, label: "PromoPricing.basePrice", payload: .int(price), depth: 1, op: op),
            TraceEvent(seq: 3, kind: .ret, label: "DiscountDesk.discount", payload: .int(answer), op: op)
        ]
    }
}

// MARK: - Following the advice

extension OutputSpreadTests {
    func testMakingTheEarlyReturnFlagsRareLetsMostRunsReachTheDiscount() async {
        let verdict = await deskSpec(flags: SeamDomain.bool.rarely(false)).verify(candidate: makeDesk)
        guard let discount = verdict.outputs?.operations.first(where: { $0.label == "discount" }) else {
            return XCTFail("the verdict measures every declared op\n\(verdict.report())")
        }

        XCTAssertEqual(verdict.verdict, .equivalent, verdict.report())
        XCTAssertFalse(discount.isStarved, discount.dominanceSentence)
        XCTAssertLessThan(discount.dominantShare, 0.5, "two fair coins leave a quarter of runs past both guards")
    }
}
