import Foundation
import Network
import Security

struct TransferEndpoint {
    static let ports: ClosedRange<UInt16> = 53317 ... 53327
    static let portKey = "fileTransfer.lastPort"
    var tls: TransferTLS?
    var preferredPort = ports.lowerBound
    let localName: String?

    init(userName: String = NSUserName()) {
        // Keep the account short name within one DNS label. A period must not add a subdomain.
        let label = userName.split { !$0.isASCII || !($0.isLetter || $0.isNumber || $0 == "-") }
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            .lowercased()
        localName = (1 ... 63).contains(label.utf8.count) ? label + ".jarvis.local" : nil
    }

    var candidates: [UInt16] {
        guard Self.ports.contains(preferredPort) else { return Array(Self.ports) }
        return [preferredPort] + Self.ports.filter { $0 != preferredPort }
    }

    func address(ip: String, port: UInt16, useIP: Bool = false) -> String {
        if let tls {
            return "https://\(tls.host):\(port)/"
        }
        let host = useIP ? ip : (localName ?? ip)
        return "http://\(host):\(port)/"
    }

    /// Cookies are scoped to a host, not a port. Keep simultaneous shares separate.
    var cookieName: String {
        (tls == nil ? "" : "__Host-") + "lan_session_\(preferredPort)"
    }

    func sessionID(in headers: [String: String]) -> String? {
        cookie(cookieName, in: headers)
    }

    var deviceCookieName: String {
        (tls == nil ? "" : "__Secure-") + "lan_device_\(preferredPort)"
    }

    func cookie(_ name: String, in headers: [String: String]) -> String? {
        let prefix = name + "="
        return headers["cookie"]?.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    func accepts(_ headers: [String: String], ip: String) -> Bool {
        guard let host = headers["host"]?.lowercased() else { return false }
        let origin = (tls == nil ? "http://" : "https://") + host + "/"
        guard origin == address(ip: ip, port: preferredPort)
            || origin == address(ip: ip, port: preferredPort, useIP: true) else { return false }
        guard let source = headers["origin"] else { return true }
        return source.lowercased() + "/" == origin
    }

    func parameters() -> NWParameters {
        guard let tls else { return .tcp }
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, tls.identity)
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        return NWParameters(tls: options)
    }
}

/// The identity lives only in this process. The receiving devices must already
/// trust its issuer and resolve the certificate's host to this Mac.
struct TransferTLS {
    let host: String
    let identity: sec_identity_t

    init(host: String, pkcs12: Data, password: String) throws {
        let name = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard name.count <= 253, labels.allSatisfy({ label in
            (1 ... 63).contains(label.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }) else { throw ConfigurationError.host }

        let options: [CFString: Any] = [kSecImportExportPassphrase: password, kSecImportToMemoryOnly: true]
        var imported: CFArray?
        guard SecPKCS12Import(pkcs12 as CFData, options as CFDictionary, &imported) == errSecSuccess,
              let entry = (imported as? [[String: AnyObject]])?.first,
              let item = entry[kSecImportItemIdentity as String], CFGetTypeID(item) == SecIdentityGetTypeID(),
              let chain = entry[kSecImportItemCertChain as String] as? [SecCertificate], !chain.isEmpty
        else { throw ConfigurationError.identity }
        let key = unsafeDowncast(item, to: SecIdentity.self)
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(chain as CFArray, SecPolicyCreateSSL(true, name as CFString), &trust) == errSecSuccess,
              let trust, SecTrustEvaluateWithError(trust, nil),
              let identity = sec_identity_create_with_certificates(key, Array(chain.dropFirst()) as CFArray)
        else { throw ConfigurationError.trust }
        self.host = name
        self.identity = identity
    }

    enum ConfigurationError: LocalizedError {
        case host, identity, trust
        var errorDescription: String? {
            switch self {
            case .host: "请输入域名或 IPv4 地址，不要包含协议、端口或路径。"
            case .identity: "请检查证书密码和文件，证书必须包含私钥。"
            case .trust: "证书未受信任、已过期或与地址不匹配。请检查证书链和域名。"
            }
        }
    }
}
