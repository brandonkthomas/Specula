import Foundation
import Testing
@testable import SpeculaCore

struct RecentHistoryTests {
    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: 120_000 + seconds) }

    private func sample(_ second: TimeInterval, cpu: Double?) -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.date = date(second)
        snapshot.readers[.cpu] = cpu == nil ? .failed("test") : .working
        snapshot.cpu.user = cpu ?? 0
        return snapshot
    }

    private func averages(_ history: RecentHistory, _ count: Int, _ width: TimeInterval, _ second: TimeInterval) -> [Double?] {
        history.averages(of: .cpuUser, count: count, width: width, endingAt: date(second)).map { $0.map { ($0 * 1e6).rounded() / 1e6 } }
    }

    @Test func averagesByTimeWhateverTheSampleRate() {
        var history = RecentHistory()
        for second in stride(from: 5.0, through: 10, by: 5) { history.append(sample(second, cpu: 0.1)) }
        for second in 11...20 { history.append(sample(Double(second), cpu: 0.2)) }
        #expect(averages(history, 3, 10, 19) == [nil, 0.1, 0.2])
    }

    @Test func fillsBarsNarrowerThanTheTimeBetweenSamples() {
        var history = RecentHistory()
        for second in stride(from: 5.0, through: 60, by: 5) { history.append(sample(second, cpu: second / 100)) }
        let bars = averages(history, 30, 2, 59)
        #expect(bars.allSatisfy { $0 != nil })
        #expect(bars[0] == 0.05 && bars[29] == 0.6)
    }

    @Test func leavesSleepAndFailedReadingsEmpty() {
        var history = RecentHistory()
        history.append(sample(5, cpu: 0.1))
        history.append(sample(15, cpu: nil))
        history.append(sample(50, cpu: 0.3))
        #expect(averages(history, 5, 10, 49) == [0.1, nil, nil, nil, 0.3])
        #expect(history.last(.cpuUser) == 0.3)
    }

    @Test(arguments: [(30, 2.0), (30, 10.0), (30, 30.0), (30, 60.0), (30, 120.0)])
    func aBarKeepsItsValueWhileItAges(count: Int, width: TimeInterval) {
        func value(_ second: Int) -> Double { Double((second * 7_919) % 100) / 100 }
        var history = RecentHistory()
        for now in stride(from: 2, through: 4_100, by: 2) {
            history.append(sample(Double(now), cpu: value(now)))
            guard now > 3_620, now % 14 == 0 else { continue }
            // Whatever was in a finished bar must be there until it leaves the graph.
            let first = Int((Double(now) / width).rounded(.down)) - (count - 1)
            for (index, bar) in averages(history, count, width, Double(now)).enumerated().dropLast() {
                let seconds = stride(from: (first + index) * Int(width) + 2, through: (first + index + 1) * Int(width), by: 2)
                let expected = seconds.map(value).reduce(0, +) / (width / 2)
                #expect(abs((bar ?? -1) - expected) < 0.00001, "bar \(index) at \(now)")
            }
        }
    }

    @Test func startsOverWhenTheClockIsSetBack() {
        var history = RecentHistory()
        for second in 1...1_000 { history.append(sample(Double(second), cpu: 0.1)) }
        history.append(sample(500, cpu: 0.2))
        #expect(history.figures.spans.count == 1)
        #expect(averages(history, 2, 10, 499) == [nil, 0.2])
    }

    @Test func aMacWithoutABatteryHasNoPowerReadingRatherThanZero() {
        var history = RecentHistory()
        var snapshot = sample(5, cpu: 0)
        snapshot.readers[.battery] = .working
        history.append(snapshot)
        #expect(history.last(.power) == nil)
        snapshot.date = date(10)
        snapshot.battery.isPresent = true
        snapshot.battery.systemPower = 12
        history.append(snapshot)
        #expect(history.last(.power) == 12)
    }
}
