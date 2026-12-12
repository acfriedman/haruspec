import Foundation
import Haruspec
import Testing

// The README's suite shape under Approachable Concurrency. This target turns on
// `NonisolatedNonsendingByDefault` (see Package.swift), as a new Xcode project does, so a test
// method runs in its caller's isolation. A stored, non-`Sendable` subject must reach `check` without
// crossing an isolation boundary; if the engine's async entry points were `@concurrent`, this file
// would not compile (haruspec#40).

@Haruspec
protocol Counter: AnyObject {
    init(start: Int)
    func increment() -> Int
}

final class LegacyCounter: Counter {
    private var count: Int
    init(start: Int) {
        count = start
    }

    func increment() -> Int {
        count += 1
        return count
    }
}

final class PortedCounter: Counter {
    private var count: Int
    init(start: Int) {
        count = start
    }

    func increment() -> Int {
        count += 1
        return count
    }
}

struct StoredSubjectTests {
    private let subject = Spec<Counter>()
        .provides(Int.self) { _ in 0 }
        .baselined(on: LegacyCounter.self)

    @Test func portMatchesBaseline() async throws {
        try await subject.check(PortedCounter.self)
    }
}

/// The same suite under default main-actor isolation: the check runs on the main actor.
@MainActor struct MainActorStoredSubjectTests {
    private let subject = Spec<Counter>()
        .provides(Int.self) { _ in 0 }
        .baselined(on: LegacyCounter.self)

    @Test func portMatchesBaseline() async throws {
        try await subject.check(PortedCounter.self)
    }
}
