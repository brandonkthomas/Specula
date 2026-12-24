import Testing
@testable import SpeculaCore

struct CPULedgerTests {
    typealias Reading = CPULedger.Reading

    private func process(_ pid: Int32, parent: Int32 = 1, own: UInt64, children: UInt64 = 0, start: Int64 = 0,
                         new: Bool = false, hidden: Bool = false) -> Reading {
        Reading(pid: pid, start: start, ppid: parent, own: own, children: children, isNew: new, isHidden: hidden)
    }

    @Test func chargesOnlyWhatChangedSinceTheLastSample() {
        var ledger = CPULedger()
        #expect(ledger.advance([process(10, own: 500)]).isEmpty)
        #expect(ledger.advance([process(10, own: 530)])[10] == .init(own: 30))
    }

    @Test func chargesANewProcessFromLaunchButNotOneThatOnlyBecameVisible() {
        var ledger = CPULedger()
        _ = ledger.advance([])
        let charges = ledger.advance([process(10, own: 40, new: true), process(11, own: 9_000)])
        #expect(charges[10] == .init(own: 40))
        #expect(charges[11] == nil)
    }

    @Test func chargesAChildThatWasNeverSeenToItsParent() {
        var ledger = CPULedger()
        _ = ledger.advance([process(10, own: 100)])
        #expect(ledger.advance([process(10, own: 105, children: 80)])[10] == .init(own: 5, exited: 80))
    }

    @Test func doesNotChargeAFinishedChildTwice() {
        var ledger = CPULedger()
        _ = ledger.advance([process(10, own: 0)])
        _ = ledger.advance([process(10, own: 0), process(11, parent: 10, own: 60, new: true)])
        // The child used 75 in all, 60 of which was charged while it ran.
        #expect(ledger.advance([process(10, own: 0, children: 75)])[10] == .init(exited: 15))
    }

    @Test func followsAWholeTreeThatFinishedAtOnce() {
        var ledger = CPULedger()
        _ = ledger.advance([process(10, own: 0), process(11, parent: 10, own: 5), process(12, parent: 11, own: 100)])
        // 12 ended at 110 and was waited for by 11, which ended at 7 and was waited for by 10.
        #expect(ledger.advance([process(10, own: 0, children: 117)])[10] == .init(exited: 12))
    }

    @Test func remembersAnExitTheParentHasNotWaitedForYet() {
        var ledger = CPULedger()
        _ = ledger.advance([process(10, own: 0), process(11, parent: 10, own: 100)])
        #expect(ledger.advance([process(10, own: 0)])[10] == nil)
        #expect(ledger.advance([process(10, own: 0, children: 103)])[10] == .init(exited: 3))
        // Forgotten after that: later children are charged in full.
        #expect(ledger.advance([process(10, own: 0, children: 143)])[10] == .init(exited: 40))
    }

    @Test func handlesAChildThatExitsBetweenReadingItAndItsParent() {
        var ledger = CPULedger()
        _ = ledger.advance([process(11, parent: 10, own: 5_000), process(10, own: 0)])
        let charges = ledger.advance([process(11, parent: 10, own: 5_001), process(10, own: 0, children: 5_002)], isGone: { $0 == 11 })
        #expect(charges[10] == .init(exited: 2))
    }

    @Test func treatsAReusedPidAsAnotherProcess() {
        var ledger = CPULedger()
        _ = ledger.advance([process(10, own: 500, start: 1)])
        #expect(ledger.advance([process(10, own: 20, start: 2, new: true)])[10] == .init(own: 20))
    }

    @Test func ignoresTheLifetimeOfAHiddenChild() {
        var ledger = CPULedger()
        _ = ledger.advance([process(10, own: 0), process(11, parent: 10, own: 0, hidden: true)])
        // `sudo` ran for an hour and ended: its parent must not show an hour of CPU in one sample.
        #expect(ledger.advance([process(10, own: 1, children: 900_000)])[10] == .init(own: 1))
    }
}
