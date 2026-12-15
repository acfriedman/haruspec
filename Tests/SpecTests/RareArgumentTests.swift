@testable import HaruspecCore
import HaruspecSeams
@testable import HaruspecSpec
import XCTest

// Rare values reach every place a spec declares a domain: a seam (`Seam(_:_:)`), an op argument
// (`Amend.varying(_:over:)`), and a generated model's field (`FieldSeams`). Each keeps the golden run on
// a common value, so ordering-only runs walk the code past the guard.

/// A model whose membership flag is a guard: non-members return early.
private struct Shopper: SeamGenerated {
    let isMember: Bool
    let visits: Int64
    let tier: String

    static func generated(from fields: FieldSeams) -> Shopper {
        Shopper(
            isMember: fields.bool("isMember", rarely: false),
            visits: fields.int("visits", in: 0 ... 12, rarely: 0 ... 0),
            tier: fields.string("tier", oneOf: ["gold", "silver", "banned"], rarely: ["banned"])
        )
    }
}

final class RareArgumentTests: XCTestCase {
    func testARareArgumentValueKeepsTheGoldenOnACommonValue() {
        let express = ArgumentDomain<Bool>.bool.rarely(false)

        XCTAssertEqual(domain(of: express)?.interiorValues.first, .bool(true))
        XCTAssertEqual(domain(of: express)?.boundaryValues, [.bool(false), .bool(true)])
    }

    func testANamedRareArgumentKeepsItsName() {
        let code = ArgumentDomain<String>.oneOf("NOPE", "SAVE10").named("code").rarely("NOPE")

        XCTAssertEqual(code.key(for: "applyPromo", at: 0), "applyPromo.code")
        XCTAssertEqual(domain(of: code)?.interiorValues.first, .string("SAVE10"))
    }

    func testAnIntegerArgumentTakesARareBand() {
        let quantity = ArgumentDomain<Int>.int(0 ... 9).rarely(...0)

        XCTAssertEqual(domain(of: quantity)?.interiorValues.first, .int(4))
    }

    func testAWeightedArgumentsGoldenIsItsHeaviestValue() {
        XCTAssertEqual(
            domain(of: ArgumentDomain<String>.weighted(["NOPE": 1, "SAVE10": 9]))?.interiorValues.first,
            .string("SAVE10")
        )
        XCTAssertEqual(domain(of: ArgumentDomain<Int>.weighted([0: 1, 3: 9]))?.interiorValues.first, .int(3))
        XCTAssertEqual(
            domain(of: ArgumentDomain<Bool>.weighted([false: 1, true: 9]))?.interiorValues.first,
            .bool(true)
        )
    }

    /// Returns the single domain a scalar argument contributes.
    ///
    /// - Parameter argument: The argument.
    /// - Returns: Its domain under the op `op`, first position.
    private func domain(of argument: ArgumentDomain<some Any>) -> SeamDomain? {
        argument.contributions(for: "op", at: 0).first?.domain
    }

    func testAModelsFieldsDeclareTheirRareValues() {
        let fields = Dictionary(
            ArgumentDomain<Shopper>.generated(Shopper.self).contributions(for: "op", at: 0)
                .map { ($0.seam, $0.domain) },
            uniquingKeysWith: { first, _ in first }
        )

        XCTAssertEqual(fields["Shopper.isMember"]?.interiorValues.first, .bool(true))
        XCTAssertEqual(fields["Shopper.visits"]?.interiorValues.first, .int(6))
        XCTAssertEqual(fields["Shopper.tier"]?.interiorValues.first, .string("gold"))
        XCTAssertEqual(fields["Shopper.tier"]?.boundaryValues.last, .string("banned"))
    }

    func testTheDocumentedSpellingsTypeCheck() {
        let amendments = [
            Amend("checkout").varying("express", over: .bool.rarely(false)),
            Amend("applyPromo").varying("code", over: .oneOf("SAVE10", "save10", "NOPE").rarely("NOPE")),
            Amend("reserve").varying("quantity", over: .int(0 ... 9).rarely(...0)),
            Amend("applyPromo").varying("code", over: .weighted(["SAVE10": 6, "save10": 3, "NOPE": 1]))
        ]
        _ = Seam("Pricing.discountRate", .optional(.double(0 ... 0.5)).rarely(nil))
        _ = Seam("Flags.express", .weighted([true: 19, false: 1]))

        XCTAssertEqual(amendments.count, 4)
    }

    func testTheAdviceQuotesAStringItSuggestsMakingRare() {
        XCTAssertEqual(OperationOutputs.literal("NOPE"), "\"NOPE\"")
        XCTAssertEqual(OperationOutputs.literal("\"two words\""), "\"two words\"")
        XCTAssertEqual(OperationOutputs.literal("nil"), "nil")
        XCTAssertEqual(OperationOutputs.literal("false"), "false")
        XCTAssertEqual(OperationOutputs.literal("-3"), "-3")
    }
}
