import Foundation

@MainActor
@Observable
final class SleepTimerService {
    private(set) var endDate: Date?
    private(set) var totalDuration: TimeInterval = 0
    private(set) var remainingSeconds: TimeInterval = 0
    var onFire: (() -> Void)?

    var isActive: Bool { endDate != nil }

    var progress: Double {
        guard totalDuration > 0 else { return 0 }
        return max(0, min(1, 1.0 - remainingSeconds / totalDuration))
    }

    private var timerTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?

    func schedule(minutes: Double) {
        cancel()
        guard minutes.isFinite, minutes > 0 else { return }
        let duration = minutes * 60
        totalDuration = duration
        remainingSeconds = duration
        endDate = Date().addingTimeInterval(duration)

        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { break }
                guard let self, let target = self.endDate else { break }
                let remaining = target.timeIntervalSinceNow
                if remaining <= 0 {
                    // Wall-clock expired (e.g. Mac slept past endDate while
                    // ContinuousClock paused) — fire immediately.
                    self.fire()
                    break
                }
                self.remainingSeconds = remaining
            }
        }

        timerTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) }
            catch { return }
            guard let self, self.isActive else { return }
            self.fire()
        }
    }

    func cancel() {
        timerTask?.cancel()
        tickTask?.cancel()
        timerTask = nil
        tickTask = nil
        endDate = nil
        remainingSeconds = 0
        totalDuration = 0
    }

    private func fire() {
        let callback = onFire
        cancel()
        callback?()
    }
}
