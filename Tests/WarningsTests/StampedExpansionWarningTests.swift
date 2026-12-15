import Foundation
import Haruspec
import XCTest

// This target builds with `-warnings-as-errors`, so a stamp whose expansion warns fails to compile here
// (#53, #54). The protocols are the issues' own, plus an async requirement whose argument is not
// Sendable, the case the forwarder's argument box exists for.

/// Async requirements whose arguments are all Sendable.
@Haruspec("Pricing")
protocol Pricing: AnyObject {
    @MainActor
    func quote(sku: String, quantity: Int?, member: Bool) async -> Int
}

/// A collection-returning requirement with an argument, which a double answers without a seam read.
@Haruspec("Catalog")
protocol Catalog: AnyObject {
    @MainActor
    func skus(category: Int) async -> [String]
}

/// A mutable basket, deliberately not Sendable.
final class Basket {
    var lines: [String] = []
}

/// An async requirement whose argument is not Sendable.
@Haruspec("Packing")
protocol Packing: AnyObject {
    func pack(_ basket: Basket) async -> Int
}

private final class CountingPacker: Packing {
    func pack(_ basket: Basket) async -> Int {
        basket.lines.count
    }
}

final class StampedExpansionWarningTests: XCTestCase {
    func testTheForwarderHandsANonSendableArgumentThroughUnchanged() async {
        let basket = Basket()
        basket.lines = ["MUG", "BEANS"]

        let packed = await TracedPacking(CountingPacker()).pack(basket)

        XCTAssertEqual(packed, 2)
    }
}
