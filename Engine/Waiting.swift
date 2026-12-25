import Foundation

/// For calls that a slow disk, a dead network share or a system service can hold up. They get a thread of
/// their own, because a few stuck calls would use up Swift's shared threads.
enum Waiting {
    static func elsewhere<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { answer in start { answer.resume(returning: work()) } }
    }

    /// The answer if it comes in time. Otherwise nil, and `late` gets it when it does come, on another thread.
    static func atMost<T: Sendable>(_ seconds: Double, for work: @escaping @Sendable () -> T, late: @escaping @Sendable (T) -> Void = { _ in }) -> T? {
        let state = Guarded<(answer: T?, gaveUp: Bool)>((nil, false)), done = DispatchSemaphore(value: 0)
        start {
            let answer = work()
            let isLate = state.withLock { if !$0.gaveUp { $0.answer = answer }; return $0.gaveUp }
            if isLate { late(answer) } else { done.signal() }
        }
        _ = done.wait(timeout: .now() + seconds)
        return state.withLock { $0.gaveUp = $0.answer == nil; return $0.answer }
    }

    private static func start(_ work: @escaping @Sendable () -> Void) {
        let thread = Thread(block: work)
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}
