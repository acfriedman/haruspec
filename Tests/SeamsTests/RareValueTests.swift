@testable import HaruspecCore
@testable import HaruspecSeams
import XCTest

/// Checks that a domain naming its early-return values rare gives the rest of the domain most of the
/// draws, while the edge schedule still tries each rare value and the golden template reads a common one.
/// Drawn uniformly, each guard on a flag, a nil, or a zero count halves the runs that reach the code after it.
final class RareValueTests: XCTestCase {
    /// Returns how often each reading turns up in `count` draws from `domain`.
    ///
    /// - Parameters:
    ///   - domain: The domain to draw from.
    ///   - count: How many draws to take.
    /// - Returns: Each reading's share of the draws, keyed by its canonical string.
    private func shares(_ domain: SeamDomain, draws count: Int = 4000) -> [String: Double] {
        var rng = SplitMix64(seed: 11)
        var tally: [String: Int] = [:]
        for _ in 0 ..< count {
            tally[domain.sample(using: &rng).canonicalString, default: 0] += 1
        }
        return tally.mapValues { Double($0) / Double(count) }
    }

    // MARK: - Draws

    func testARareFlagValueTakesItsShareOfTheDraws() {
        let drawn = shares(SeamDomain.bool.rarely(false))

        XCTAssertEqual(drawn["false"] ?? 0, 0.05, accuracy: 0.015)
        XCTAssertEqual(drawn["true"] ?? 0, 0.95, accuracy: 0.015)
    }

    func testTheShareIsTheAuthors() {
        let drawn = shares(SeamDomain.bool.rarely(false, share: 0.2))

        XCTAssertEqual(drawn["false"] ?? 0, 0.2, accuracy: 0.03)
    }

    func testRareValuesShareTheirShareAndTheRestSpreadsUniformly() {
        let drawn = shares(SeamDomain.oneOf("SAVE10", "save10", "NOPE", "").rarely("NOPE", ""))

        XCTAssertEqual((drawn["\"NOPE\""] ?? 0) + (drawn["\"\""] ?? 0), 0.05, accuracy: 0.015)
        XCTAssertEqual(drawn["\"SAVE10\""] ?? 0, 0.475, accuracy: 0.03)
        XCTAssertEqual(drawn["\"save10\""] ?? 0, 0.475, accuracy: 0.03)
    }

    func testARareBandIsDrawnRarelyAndTheRestOfTheRangeOften() {
        let drawn = shares(SeamDomain.int(0 ... 12).rarely(...2))
        let rare = (0 ... 2).reduce(0.0) { $0 + (drawn["\($1)"] ?? 0) }

        XCTAssertEqual(rare, 0.05, accuracy: 0.015)
        XCTAssertNotNil(drawn["3"], "the band's neighbour is common")
        XCTAssertNil(drawn["-1"], "a band reaching past the range is narrowed to it")
    }

    func testAnOptionalsMissingValueCanBeMadeRare() {
        let drawn = shares(SeamDomain.optional(.int(1 ... 5)).rarely(nil))

        XCTAssertEqual(drawn["null"] ?? 0, 0.05, accuracy: 0.015)
    }

    func testAWeightedDomainDrawsInProportion() {
        let drawn = shares(SeamDomain.weighted(["SAVE10": 6, "save10": 3, "NOPE": 1]))

        XCTAssertEqual(drawn["\"SAVE10\""] ?? 0, 0.6, accuracy: 0.03)
        XCTAssertEqual(drawn["\"save10\""] ?? 0, 0.3, accuracy: 0.03)
        XCTAssertEqual(drawn["\"NOPE\""] ?? 0, 0.1, accuracy: 0.03)
    }

    // MARK: - Edges, golden, and ends

    func testEveryRareValueIsStillAnEdge() {
        XCTAssertEqual(SeamDomain.bool.rarely(false).boundaryValues, [.bool(false), .bool(true)])
        XCTAssertEqual(
            SeamDomain.int(0 ... 12).rarely(5).boundaryValues.map(\.canonicalString),
            ["0", "12", "1", "11", "5"],
            "a rare value inside the range joins the edges"
        )
    }

    func testTheGoldenTemplateReadsACommonValue() {
        XCTAssertEqual(SeamDomain.bool.rarely(false).interiorValues.first, .bool(true))
        XCTAssertEqual(SeamDomain.int(0 ... 12).rarely(6).interiorValues.first, .int(3))
        XCTAssertEqual(SeamDomain.oneOf("NOPE", "SAVE10").rarely("NOPE").interiorValues.first, .string("SAVE10"))
    }

    func testAWeightedDomainsGoldenIsItsHeaviestValue() {
        let domain = SeamDomain.weighted([false: 1, true: 19])

        XCTAssertEqual(domain.interiorValues.first, .bool(true))
        XCTAssertEqual(domain.boundaryValues, [.bool(false), .bool(true)])
        XCTAssertEqual(domain.extremes.low, .bool(false))
    }

    func testARareDomainKeepsItsBasesEnds() {
        XCTAssertEqual(SeamDomain.int(0 ... 12).rarely(0).extremes.low, .int(0))
        XCTAssertEqual(SeamDomain.int(0 ... 12).rarely(0).extremes.high, .int(12))
    }

    // MARK: - Generation

    func testGeneratedVariantsMostlyReadTheCommonValue() {
        let template = CassetteData(tracks: ["Flags.enabled": [.bool(true)]])
        let variants = template.generatedVariants(
            count: 200,
            varying: ["Flags.enabled": SeamDomain.bool.rarely(false)],
            seed: 3
        )
        let off = variants.filter { $0.tracks["Flags.enabled"] == [.bool(false)] }.count

        XCTAssertGreaterThan(off, 0, "the edge schedule still tries the rare value")
        XCTAssertLessThan(off, 25, "a fair coin would read false in about 100 of 200")
    }
}
