import Foundation
import os

/// Keeps the processor from slowing down while it waits for the Neural Engine.
/// Between the stages of the hand detector the processor has nothing to do, so macOS lowers its clock, and the Neural
/// Engine slows down with it: 17 ms per picture instead of 8 on an M4, too slow for 60 a second. A helper that wakes up
/// every 50 us during the call prevents that. It uses less processor time in all (20% of a core instead of 53%).
/// A real-time thread or a latency-critical activity does not help. Measure with --bench.
final class Awake {
    private let on = OSAllocatedUnfairLock(initialState: false), go = DispatchSemaphore(value: 0)

    init() {
        let on = on, go = go
        let t = Thread { while true { go.wait(); while on.withLock({ $0 }) { usleep(50) } } }
        t.name = "awake"; t.qualityOfService = .userInteractive
        t.start()
    }

    func during<T>(_ work: () -> T) -> T {
        on.withLock { $0 = true }
        go.signal()
        defer { on.withLock { $0 = false } }
        return work()
    }
}
