import Foundation

struct PairingResponse {
    let status: Int
    let headers: [String]

    init(_ status: Int, cookies: [String] = []) {
        self.status = status
        headers = ["Cache-Control: no-store"] + cookies.map { "Set-Cookie: " + $0 }
    }
}

extension HTTPServer {
    /// Called on the listener queue. Only the pairing endpoint receives the persistent cookie.
    func pair(headers: [String: String], client: String) -> PairingResponse {
        let token = endpoint.cookie(endpoint.deviceCookieName, in: headers)
        var cookies: [String] = []
        do {
            switch headers["x-jarvis-action"] {
            case "forget":
                if let token {
                    try codeStore?.forget(token)
                }
                if let id = session(for: headers, clientIP: client) {
                    endSession(id)
                }
                return PairingResponse(204, cookies: [endpoint.sessionCookie(nil), endpoint.deviceCookie(nil)])
            case "resume":
                guard let token, codeStore?.recognizes(token, code: attempts.code) == true else {
                    return PairingResponse(401)
                }
            case nil:
                let status = attempts.authorize(headers["x-jarvis-code"], client: client)
                guard status == 200 else { return PairingResponse(status) }
                cookies = try deviceCookies(remember: headers["x-jarvis-remember"] == "1", token: token)
            default:
                return PairingResponse(400)
            }
        } catch {
            return PairingResponse(500)
        }
        let id = session(for: headers, clientIP: client) ?? newSession(clientIP: client)
        cookies.insert(endpoint.sessionCookie(id), at: 0)
        return PairingResponse(204, cookies: cookies)
    }

    private func deviceCookies(remember: Bool, token: String?) throws -> [String] {
        if remember, let codeStore {
            let newToken = try codeStore.remember(code: attempts.code, replacing: token)
            return [endpoint.deviceCookie(newToken)]
        }
        guard let token else { return [] }
        try codeStore?.forget(token)
        return [endpoint.deviceCookie(nil)]
    }
}

private extension TransferEndpoint {
    var cookieFlags: String {
        "; HttpOnly; SameSite=Strict" + (tls == nil ? "" : "; Secure")
    }

    func sessionCookie(_ id: String?) -> String {
        cookieName + "=" + (id ?? "") + "; Path=/" + cookieFlags + (id == nil ? "; Max-Age=0" : "")
    }

    func deviceCookie(_ token: String?) -> String {
        let lifetime = token == nil ? 0 : TransferCodeStore.deviceLifetime
        return deviceCookieName + "=" + (token ?? "") + "; Path=/api/pair; Max-Age=\(lifetime)" + cookieFlags
    }
}
