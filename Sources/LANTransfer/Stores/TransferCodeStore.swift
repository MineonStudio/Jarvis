import CryptoKit
import Foundation

/// Stored separately from shared files and transfer history, scoped to the app edition.
final class TransferCodeStore: @unchecked Sendable {
    // The UI changes codes while the server queue pairs devices. Serialize read-modify-write
    // operations so a late pairing cannot restore a previous code or its credentials.
    private let lock = NSLock()
    static let deviceLifetime = 90 * 24 * 60 * 60
    private struct State: Codable {
        let code: String
        var devices: [String: Date] = [:]
    }

    let fileURL: URL

    init(root: URL) {
        fileURL = root.appendingPathComponent("Private", isDirectory: true)
            .appendingPathComponent("connection-code")
    }

    static func isValid(_ code: String) -> Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (48 ... 57).contains($0) }
    }

    private static let randomMode = "random-per-share"

    private func read() throws -> State? {
        do {
            let data = try Data(contentsOf: fileURL)
            if let value = String(data: data, encoding: .utf8) {
                if value == Self.randomMode {
                    return nil
                }
                if Self.isValid(value) {
                    return State(code: value)
                }
            }
            let state = try JSONDecoder().decode(State.self, from: data)
            guard Self.isValid(state.code) else { throw CodeError.invalid }
            return state
        } catch CocoaError.fileReadNoSuchFile {
            let state = State(code: FileTransferAccessToken.generate())
            try write(Data(state.code.utf8))
            return state
        }
    }

    func loadOrCreate() throws -> String? {
        try lock.withLock { try read()?.code }
    }

    func save(_ code: String?) throws {
        if let code, !Self.isValid(code) {
            throw CodeError.invalid
        }
        try lock.withLock {
            // Replacing the code atomically revokes every remembered device, even on a later change back.
            try write(Data((code ?? Self.randomMode).utf8))
        }
    }

    private func digest(_ token: String) -> String {
        Data(SHA256.hash(data: Data(token.utf8))).base64EncodedString()
    }

    func remember(code: String, replacing previous: String?, now: Date = Date()) throws -> String {
        try lock.withLock {
            guard var state = try read(), state.code == code else { throw CodeError.invalid }
            state.devices = state.devices.filter { $0.value > now }
            if let previous {
                state.devices.removeValue(forKey: digest(previous))
            }
            if state.devices.count >= 64, let oldest = state.devices.min(by: { $0.value < $1.value }) {
                state.devices.removeValue(forKey: oldest.key)
            }
            let token = UUID().uuidString + UUID().uuidString
            state.devices[digest(token)] = now.addingTimeInterval(TimeInterval(Self.deviceLifetime))
            try write(JSONEncoder().encode(state))
            return token
        }
    }

    func recognizes(_ token: String, code: String, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let state = try? read(), state.code == code, let expiry = state.devices[digest(token)] else { return false }
            return expiry > now
        }
    }

    func forget(_ token: String) throws {
        try lock.withLock {
            guard var state = try read(), state.devices.removeValue(forKey: digest(token)) != nil else { return }
            try write(JSONEncoder().encode(state))
        }
    }

    private func write(_ data: Data) throws {
        let manager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: permissions)
        let attributes = try manager.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CodeError.save }
        try manager.setAttributes(permissions, ofItemAtPath: directory.path)

        // Publish the new code only after the private file is ready.
        let temporary = directory.appendingPathComponent(UUID().uuidString)
        try data.write(to: temporary, options: .withoutOverwriting)
        defer { try? manager.removeItem(at: temporary) }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        guard rename(temporary.path, fileURL.path) == 0 else { throw CodeError.save }
    }

    private enum CodeError: LocalizedError {
        case invalid, save

        var errorDescription: String? {
            switch self {
            case .invalid: "连接码必须是 6 位数字。"
            case .save: "无法保存连接码，请检查文件传输目录权限。"
            }
        }
    }
}
