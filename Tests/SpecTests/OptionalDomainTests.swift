import Foundation
import HaruspecCore
import HaruspecMacros
import HaruspecSeams
@testable import HaruspecSpec
import HaruspecTrace
import XCTest

// A missing optional argument is often the case most likely to differ between two implementations,
// and a domain that could not produce `nil` left a sentinel as the only way to reach it: a value spent
// from the range, a report that printed `-1`, and edges shifted by one. `.optional` makes "missing" a
// value of its own (#43).

/// A window query over nine slotted events, where a missing bound means unbounded.
@Haruspec
protocol SlotAgenda: AnyObject {
    func events(start: Int?, end: Int?)
}

/// The baseline: a missing start opens the window before the first slot.
private final class OpenStartAgenda: SlotAgenda {
    private let center: NotificationCenter
    init(center: NotificationCenter) {
        self.center = center
    }

    func events(start: Int?, end: Int?) {
        publish(Array((0 ... 8).filter { slot in slot >= (start ?? .min) && slot <= (end ?? .max) }))
    }

    private func publish(_ slots: [Int]) {
        center.post(name: .init("AgendaQueried"), object: nil, userInfo: ["slots": slots.description])
    }
}

/// Identical except a missing start opens the window at slot 1 — reachable only by generating `nil`.
private final class LateStartAgenda: SlotAgenda {
    private let center: NotificationCenter
    init(center: NotificationCenter) {
        self.center = center
    }

    func events(start: Int?, end: Int?) {
        let slots = (0 ... 8).filter { slot in slot >= (start ?? 1) && slot <= (end ?? .max) }
        center.post(name: .init("AgendaQueried"), object: nil, userInfo: ["slots": slots.description])
    }
}

/// A limit read from a seam rather than passed in — "sometimes there is no limit".
private final class Limiter {
    private let center: NotificationCenter
    private let limit: Int64?
    init(center: NotificationCenter, limit: Int64?) {
        self.center = center
        self.limit = limit
    }

    func take() {
        center.post(name: .init("Taken"), object: nil, userInfo: ["limited": limit != nil])
    }
}

/// A collaborator whose optional answer steers the subject.
@Haruspec
protocol Reserve: AnyObject {
    func remaining() -> Int?
}

protocol ReserveCheck: AnyObject {
    func check()
}

private final class ReserveShelf: ReserveCheck {
    private let center: NotificationCenter
    private let reserve: Reserve
    init(center: NotificationCenter, reserve: Reserve) {
        self.center = center
        self.reserve = reserve
    }

    func check() {
        center.post(name: .init("Checked"), object: nil, userInfo: ["known": reserve.remaining() != nil])
    }
}

final class OptionalDomainTests: XCTestCase {
    // MARK: - The domain

    func testMissingIsAnEdgeAndTheWrappedEdgesStay() {
        let domain = SeamDomain.optional(.int(0 ... 8))

        XCTAssertEqual(domain.boundaryValues, [.null, .int(0), .int(8), .int(1), .int(7)])
        XCTAssertEqual(domain.interiorValues, SeamDomain.int(0 ... 8).interiorValues)
        XCTAssertEqual(domain.extremes.low, .int(0), "the low-extreme variant reads the real lower bound")
        XCTAssertEqual(domain.extremes.high, .int(8))
    }

    // MARK: - Typed arguments

    func testATypedOptionalArgumentReachesNilAndBothRealBounds() async {
        let spec = Spec<SlotAgenda>("optional.typed")
            .operations {
                Op("events", varying: .optional(.int(0 ... 8)).named("start")) { agenda, start in
                    agenda.events(start: start, end: nil)
                }
            }
        let recording = Cassette(recordingPreferring: spec.goldenReadings)
        _ = await spec.capture(make: makeOpenStart, order: spec.explorationOrder(), cassette: recording)
        let golden = recording.snapshot()
        let plan = spec.explorationPlan(golden: golden, heldWorkAtGaps: false)
        let starts = plan.cassettes(forOrdering: 0).flatMap { $0.tracks["events.start"] ?? [] }

        XCTAssertEqual(golden.tracks["events.start"], [.int(4)], "the golden run stays on the present path")
        XCTAssertTrue(starts.contains(.null), "nil is tried")
        XCTAssertTrue(starts.contains(.int(0)) && starts.contains(.int(1)), "the real lower edge keeps its neighbour")
    }

    func testAMissingStartHandledDifferentlyIsCaughtAndReportedAsNil() async {
        let spec = Spec<SlotAgenda>("optional.catch") {
            Amend("events")
                .varying("start", over: .optional(.int(0 ... 8)))
                .varying("end", over: .optional(.int(0 ... 8)))
        }
        .vary { Ordering(max: 2) }
        .baselined(on: makeOpenStart)

        let held = await spec.verify(candidate: makeOpenStart)
        let caught = await spec.verify(candidate: makeLateStart)

        XCTAssertEqual(held.verdict, .equivalent, held.report())
        XCTAssertEqual(caught.verdict, .diverged, caught.report())
        XCTAssertTrue(
            caught.report().contains("events.start=nil"),
            "the counterexample names the missing start\n\(caught.report())"
        )
    }

    // MARK: - Derived arguments

    func testAnOptionalParameterDerivesTheOptionalDefault() {
        let events = DerivedSlotAgenda.derivedOps[0]
        let spec = Spec<SlotAgenda>("optional.derived").settled()

        XCTAssertEqual(events.arguments.map(\.typeName), ["Optional<Int>", "Optional<Int>"])
        XCTAssertTrue(events.arguments.allSatisfy(\.isDerivedDefault))
        guard case let .optional(.intMagnitudes(span)) = spec.seamDomains["events.start"] else {
            return XCTFail("an Int? derives .optional of the Int ladder")
        }
        XCTAssertEqual(span, SpecDefaults.derivedIntSpan)
    }

    func testTheDerivedDefaultAloneCatchesTheMissingStart() async {
        let spec = Spec<SlotAgenda>("optional.derived.catch").vary { Ordering(max: 2) }.baselined(on: makeOpenStart)

        let verdict = await spec.verify(candidate: makeLateStart)

        XCTAssertEqual(verdict.verdict, .diverged, verdict.report())
    }

    func testAnOptionalStringStaysPendingUnderItsOptionalType() {
        let pending = DerivedArgument.optional(.string("code"))

        XCTAssertNil(pending.resolution, "a String? has no honest default either")
        XCTAssertEqual(pending.typeName, "Optional<String>")
    }

    // MARK: - Seams

    func testAnOptionalSeamReadsNilWithoutASentinel() async {
        let spec = Spec<Limiter>("optional.seam")
            .operations {
                Op("take") { $0.take() }
            }
            .vary { Seam("scenario.limit", .optional(.oneOf(0, 1, 2))) }
        let make: (SeamContext) -> Limiter = { seams in
            Limiter(center: seams.notifications, limit: seams.optionalInt("scenario.limit"))
        }
        let recording = Cassette(recordingPreferring: spec.goldenReadings)
        _ = await spec.capture(make: make, order: spec.explorationOrder(), cassette: recording)
        let limits = spec.explorationPlan(golden: recording.snapshot(), heldWorkAtGaps: false)
            .cassettes(forOrdering: 0)
            .flatMap { $0.tracks["scenario.limit"] ?? [] }

        XCTAssertEqual(recording.snapshot().tracks["scenario.limit"], [.int(0)])
        XCTAssertTrue(limits.contains(.null))
    }

    func testTheOptionalReadersMapAMissingReading() {
        let cassette = Cassette(replaying: CassetteData(tracks: [
            "a": [.null],
            "b": [.null],
            "c": [.null],
            "d": [.null],
            "e": [.string("x")]
        ]))
        let seams = SeamContext(notifications: NotificationCenter(), cassette: cassette)

        XCTAssertNil(seams.optionalInt("a", default: 3))
        XCTAssertNil(seams.optionalDouble("b", default: 3))
        XCTAssertNil(seams.optionalBool("c", default: true))
        XCTAssertNil(seams.optionalString("d", default: "x"))
        XCTAssertEqual(seams.optionalInt("e", default: 3), 3, "a reading of another kind falls back")
    }

    func testADoublesOptionalReturnAnswersNilFromAMissingReading() {
        let missing = Cassette(replaying: CassetteData(tracks: ["Reserve.remaining": [.null]]))
        let present = Cassette(replaying: CassetteData(tracks: ["Reserve.remaining": [.int(2)]]))

        XCTAssertNil(DoubleReserve(SeamContext(notifications: NotificationCenter(), cassette: missing)).remaining())
        XCTAssertEqual(
            DoubleReserve(SeamContext(notifications: NotificationCenter(), cassette: present)).remaining(),
            2
        )
    }

    func testADoublesOptionalReturnSweepsOverOptional() async {
        let spec = Spec<ReserveCheck>("optional.double")
            .operations {
                Op("check") { $0.check() }
            }
            .vary { Seam("Reserve.remaining", .optional(.int(0 ... 3))) }
            .baselined(on: makeReserveShelf)

        let verdict = await spec.verify(candidate: makeReserveShelf)

        XCTAssertEqual(verdict.verdict, .equivalent, verdict.report())
        XCTAssertGreaterThan(verdict.qualification.seamPositions["Reserve.remaining"] ?? 0, 0)
    }

    // MARK: - Reports

    func testAReportPrintsAMissingValueAsNilAndQuotesTheWord() {
        XCTAssertEqual(SpecVerdict.render(.null), "nil")
        XCTAssertEqual(SpecVerdict.render(.string("nil")), "\"nil\"", "the string nil must not read as missing")
    }

    // MARK: - Helpers

    private func makeOpenStart(_ context: SeamContext) -> SlotAgenda {
        OpenStartAgenda(center: context.notifications)
    }

    private func makeLateStart(_ context: SeamContext) -> SlotAgenda {
        LateStartAgenda(center: context.notifications)
    }

    private func makeReserveShelf(_ context: SeamContext) -> ReserveCheck {
        ReserveShelf(center: context.notifications, reserve: context.double(DoubleReserve.self))
    }
}
