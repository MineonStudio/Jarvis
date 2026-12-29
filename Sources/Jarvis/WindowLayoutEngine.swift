import AppKit

/// One immutable preset per request. Only observed geometry can complete a request.
@MainActor
struct WindowLayoutEngine {
    enum Result: String {
        case applied, constrained, failed, cancelled
    }

    enum Driver {
        case native(setFrame: (CGRect) -> Void)
        case accessibility(move: (CGRect) -> Bool, resize: ((CGSize) -> Bool)?)
    }

    let readFrame: () -> CGRect?
    let driver: Driver
    var presentedFrame: () -> CGRect? = { nil }
    var isCurrent: () -> Bool = { true }
    var pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    private func checkRequest() throws {
        guard !Task.isCancelled, isCurrent() else { throw CancellationError() }
    }

    private func observe(after delay: Duration = .zero) async throws -> CGRect {
        if delay > .zero {
            try await pause(delay)
        }
        // Safari can report an AX destination immediately while WindowServer
        // is still animating. A second write then starts from the intermediate
        // frame. Wait only while the two views of this window disagree.
        var previous: CGRect?
        for _ in 0 ..< 20 {
            try checkRequest()
            guard let frame = readFrame(), !frame.isEmpty, !frame.isInfinite else { throw ReadError.unavailable }
            guard let presented = presentedFrame(), presented != frame else { return frame }
            if previous == presented, Self.matches(presented, frame) {
                return frame
            }
            previous = presented
            try await pause(.milliseconds(20))
        }
        throw ReadError.unavailable
    }

    private enum ReadError: Error {
        case unavailable
    }

    func apply(_ placement: WindowSnapPlacement, in bounds: CGRect) async -> Result {
        guard !bounds.isEmpty else { return .failed }
        let goal = placement.frame(in: bounds)
        do {
            var current = try await observe()
            for attempt in 0 ..< 4 {
                if current != goal {
                    switch driver {
                    case let .native(setFrame):
                        setFrame(goal)
                    case .accessibility(_, nil):
                        return try await align(current, placement, in: bounds)
                    case .accessibility:
                        try await adjust(current, to: goal, in: bounds, attempt: attempt)
                    }
                }
                current = try await observe(after: .milliseconds(40))
                if Self.matches(current, goal) {
                    // An application may restore its previous user size after the AX write returns.
                    current = try await observe(after: .milliseconds(180))
                    if Self.matches(current, goal) {
                        return .applied
                    }
                }
            }
            return try await align(current, placement, in: bounds)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failed
        }
    }

    private func adjust(
        _ current: CGRect, to goal: CGRect, in bounds: CGRect, attempt: Int
    ) async throws {
        guard case let .accessibility(move, resize?) = driver else { return }
        // AX grows right and down from the top-left. Make room for both sizes
        // before growing, including when moving between different displays.
        let parking = CGRect(
            x: max(bounds.minX, min(goal.minX, bounds.maxX - current.width)),
            y: max(bounds.minY, goal.maxY - current.height),
            width: current.width, height: current.height
        )
        var parked = current
        if current != parking {
            _ = move(parking)
            parked = try await observe(after: .milliseconds(25))
        }
        if parked == goal {
            return
        }

        // A system tile can ignore both moves and resizes. Step off it once,
        // only after two unsuccessful attempts and only for a tiled size.
        if attempt == 2, parked.size == current.size,
           WindowSnapPlacement.allCases.contains(where: { Self.close(parked.size, $0.frame(in: bounds).size) })
        {
            if resize(CGSize(width: max(1, parked.width - 48), height: max(1, parked.height - 48))) {
                parked = try await observe(after: .milliseconds(30))
            }
        }
        if parked.size != goal.size {
            _ = resize(goal.size)
        }
        let resized = try await observe()
        if !Self.matches(resized, goal), Self.close(resized.size, goal.size) {
            _ = move(goal)
        }
    }

    /// Keep the accepted size if the preset cannot be reached. A near miss
    /// can keep the top-left on a character grid, but still counts as a miss.
    private func align(_ current: CGRect, _ placement: WindowSnapPlacement, in bounds: CGRect) async throws -> Result {
        let goal = placement.frame(in: bounds)
        let aligned: CGRect = if abs(current.width - goal.width) <= 16, abs(current.height - goal.height) <= 16 {
            CGRect(x: goal.minX, y: goal.maxY - current.height, width: current.width, height: current.height)
        } else {
            placement.frame(preserving: current.size, in: bounds)
        }
        if !Self.matches(current, aligned) {
            switch driver {
            case let .native(setFrame):
                setFrame(aligned)
            case let .accessibility(move, _):
                _ = move(aligned)
            }
        }
        let actual = try await observe(after: .milliseconds(180))
        if Self.matches(actual, goal) {
            return .applied
        }
        return Self.matches(actual, aligned) ? .constrained : .failed
    }

    private static func close(_ lhs: CGSize, _ rhs: CGSize) -> Bool {
        abs(lhs.width - rhs.width) <= 1 && abs(lhs.height - rhs.height) <= 1
    }

    private static func matches(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        close(lhs.size, rhs.size) && abs(lhs.minX - rhs.minX) <= 1 && abs(lhs.minY - rhs.minY) <= 1
    }
}
