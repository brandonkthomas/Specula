import Foundation
import Testing
@testable import SpeculaCore

struct RecentHistoryTests {
    @Test func aMacWithoutABatteryHasNoPowerReadingRatherThanZero() {
        var history = RecentHistory()
        var snapshot = SystemSnapshot()
        snapshot.readers[.battery] = .working
        history.append(snapshot)
        #expect(history.power.last == nil)
        snapshot.battery.isPresent = true
        snapshot.battery.systemPower = 12
        history.append(snapshot)
        #expect(history.power.last == 12)
    }
}

struct RecentSeriesTests {
    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: 1_000 + seconds) }

    @Test func averagesByTimeWhateverTheSampleRate() {
        var series = RecentSeries()
        for second in stride(from: 0.0, to: 10, by: 5) { series.append(10, at: date(second)) }
        for second in stride(from: 10.0, to: 20, by: 1) { series.append(20, at: date(second)) }
        #expect(series.averages(count: 3, width: 10, endingAt: date(19)) == [nil, 10, 20])
    }

    @Test func leavesSleepAndFailedReadingsEmpty() {
        var series = RecentSeries()
        series.append(1, at: date(0))
        series.append(nil, at: date(10))
        series.append(3, at: date(40))
        #expect(series.averages(count: 5, width: 10, endingAt: date(40)) == [1, nil, nil, nil, 3])
        #expect(series.last == 3)
    }

    @Test func aFinishedSpanKeepsItsValue() {
        var series = RecentSeries()
        for second in 0..<30 { series.append(Double(second), at: date(Double(second))) }
        let before = series.averages(count: 3, width: 10, endingAt: date(29))
        series.append(100, at: date(31))
        let after = series.averages(count: 4, width: 10, endingAt: date(31))
        #expect(Array(after.prefix(3)) == before)
    }

    @Test func forgetsOldPointsAndStartsOverWhenTheClockIsSetBack() {
        var series = RecentSeries()
        for second in 0..<1_000 { series.append(1, at: date(Double(second))) }
        #expect(series.points.count <= 601)
        series.append(2, at: date(500))
        #expect(series.points.count == 1)
    }
}
