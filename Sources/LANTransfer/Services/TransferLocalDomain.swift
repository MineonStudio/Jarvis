import Darwin
import dnssd
import Foundation

/// Owns the Bonjour A record for a single sharing session. All DNS-SD callbacks
/// and teardown run on the main queue, including when a network is replaced.
@MainActor
final class TransferLocalDomain {
    enum Result {
        case published, conflict, unavailable
    }

    private var connection: DNSServiceRef?
    private var published = false
    private let notify: (Result) -> Void

    init(endpoint: TransferEndpoint, network: NetworkAddress, notify: @escaping (Result) -> Void) {
        self.notify = notify
        var address = in_addr()
        guard let name = endpoint.localName, network.interfaceIndex != 0, inet_pton(AF_INET, network.ip, &address) == 1,
              DNSServiceCreateConnection(&connection) == kDNSServiceErr_NoError,
              let connection
        else {
            notify(.unavailable)
            return
        }
        var record: DNSRecordRef?
        let result = DNSServiceRegisterRecord(
            connection, &record, kDNSServiceFlagsUnique, network.interfaceIndex,
            name + ".", UInt16(kDNSServiceType_A), UInt16(kDNSServiceClass_IN),
            UInt16(MemoryLayout<in_addr>.size), &address, 30,
            { _, _, _, error, context in
                guard let context else { return }
                let publisher = Unmanaged<TransferLocalDomain>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { publisher.handle(error) }
            }, Unmanaged.passUnretained(self).toOpaque()
        )
        guard result == kDNSServiceErr_NoError else {
            handle(result)
            return
        }
        let scheduling = DNSServiceSetDispatchQueue(connection, .main)
        guard scheduling == kDNSServiceErr_NoError else {
            handle(scheduling)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, !self.published, self.connection != nil else { return }
            self.stop()
            self.notify(.unavailable)
        }
    }

    isolated deinit {
        stop()
    }

    func stop() {
        guard let connection else { return }
        self.connection = nil
        DNSServiceRefDeallocate(connection)
    }

    private func handle(_ error: DNSServiceErrorType) {
        guard connection != nil else { return }
        if error == kDNSServiceErr_NoError {
            published = true
            notify(.published)
        } else {
            stop()
            notify(error == kDNSServiceErr_NameConflict ? .conflict : .unavailable)
        }
    }
}
