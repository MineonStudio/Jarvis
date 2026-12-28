import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class JarvisHomePointerTracker {
    var location: CGPoint? {
        didSet {
            if location != nil, location != oldValue {
                noteActivity()
            }
        }
    }

    private(set) var isIdle = true
    @ObservationIgnored private var deadline = ContinuousClock.now

    func noteActivity(at now: ContinuousClock.Instant = .now) {
        deadline = now.advanced(by: .seconds(8))
        if isIdle {
            isIdle = false
        }
    }

    /// A pointer event only extends the deadline. The view owns a single sleeper,
    /// which exits entirely when the pointer comes to rest.
    func waitForIdle() async {
        while !Task.isCancelled {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            if ContinuousClock.now >= deadline {
                isIdle = true
                return
            }
        }
    }
}
