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
            Set(discount.gates).isDisjoint(with: [
                "PromoPricing.promotionsEnabled=false",
                "PromoPricing.isMember=false"
            ]),
            "a switch held off names itself as the gate: \(discount.gates)"
        )
        let report = verdict.report()
        XCTAssertTrue(report.contains("⚠︎ discount returned the value 0 in "), report)
        XCTAssertTrue(report.contains("always returned the value 0 when it read PromoPricing."), report)
        XCTAssertTrue(report.contains("→ vary those seams so more runs reach the other answers"), report)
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
        var tally = OutputTally(comparison: .strict)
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
    }

    func testAnOpThatRecordsNothingIsNotStarved() {
        var tally = OutputTally(comparison: .strict)
        tally.observe(events: [], reads: [], ordering: ["reset"])

        let reset = tally.spread(declared: ["reset"]).operations[0]

        XCTAssertEqual(reset.dominant, "no output")
        XCTAssertFalse(reset.isStarved, "an op with nothing to compare has no answer to starve")
    }

    func testAVariedOpReadsAsOneQuietLine() {
        var tally = OutputTally(comparison: .strict)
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
        var tally = OutputTally(comparison: .strict)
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
        var tally = OutputTally(comparison: .strict)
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

        XCTAssertEqual(discount.gates, ["enabled=false", "member=false"], "the reading behind more calls first")
        XCTAssertEqual(discount.distinct, 3)
        XCTAssertEqual(
            discount.dominanceSentence,
            "discount returned the value 0 in 5 of 7 calls (71%), and 2 other answers in the rest"
        )
    }

    // MARK: - The artifact

    func testTheSpreadSurvivesTheVerdictArtifact() async throws {
        let verdict = await deskSpec().verify(candidate: makeDesk)

        let reloaded = try SpecVerdict(jsonData: verdict.jsonData())

        XCTAssertEqual(reloaded.outputs, verdict.outputs)
        XCTAssertNotNil(reloaded.outputs)
    }

    // MARK: - Helpers

    private func deskSpec() -> BaselinedSpec<DiscountDesk> {
        Spec<DiscountDesk>("outputs.desk") {
            Amend("discount").varying("sku", over: .oneOf("MUG", "BEANS")).repeating(1)
        }
        .vary {
            Ordering(max: 1)
            Budget(runs: 40)
            Seam("PromoPricing.promotionsEnabled", .bool)
            Seam("PromoPricing.isMember", .bool)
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
