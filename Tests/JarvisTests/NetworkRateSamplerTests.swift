@testable import Jarvis
import XCTest

final class NetworkRateSamplerTests: XCTestCase {
    func testAggregatesMatchingInterfacesAcrossFourGiBAndIgnoresNewInterfaces() {
        var sampler = NetworkRateSampler()
        let boundary = UInt64(UInt32.max)
        XCTAssertNil(sampler.sample(interfaces: [
            1: .init(sent: boundary, received: 300),
            2: .init(sent: 0, received: 0)
        ], at: 10))
        let result = sampler.sample(interfaces: [
            1: .init(sent: boundary + 100, received: 310),
            2: .init(sent: 50, received: 200),
            3: .init(sent: boundary, received: boundary)
        ], at: 10.5)
        XCTAssertEqual(result, NetworkRates(upload: 300, download: 420))
    }

    func testDisconnectedInterfaceCannotCauseSpikeOnReconnect() {
        var sampler = NetworkRateSampler()
        let active: [UInt16: NetworkRateSampler.Counters] = [1: .init(sent: 100, received: 10)]
        XCTAssertNil(sampler.sample(interfaces: active, at: 1))
        XCTAssertNil(sampler.sample(interfaces: [:], at: 2))
        XCTAssertNil(sampler.sample(interfaces: active, at: 3))
        XCTAssertEqual(sampler.sample(interfaces: active, at: 4), NetworkRates())
    }
}
