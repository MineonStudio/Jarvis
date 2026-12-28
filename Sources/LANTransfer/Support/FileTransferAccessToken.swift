import Foundation

enum FileTransferAccessToken {
    static func generate() -> String {
        String(format: "%06d", Int.random(in: 0 ... 999_999))
    }
}

/// Accessed only on the listener's serial queue. Attempts expire independently of sessions.
struct PairingAttempts {
    var code: String
    private var failures: [String: [TimeInterval]] = [:]

    init(code: String) {
        self.code = code
    }

    mutating func authorize(_ input: String?, client: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        failures = failures.compactMapValues { times in
            let recent = times.filter { now - $0 < 60 }
            return recent.isEmpty ? nil : recent
        }
        guard failures[client, default: []].count < 5, failures.count < 128 else { return 429 }
        guard input == code else {
            failures[client, default: []].append(now)
            return 403
        }
        failures[client] = nil
        return 200
    }
}
