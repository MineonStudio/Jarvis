import Foundation

enum TransferBatchLimit {
    static let maximumCount = 50
}

struct DownloadBatch: Sendable, Equatable {
    var id: UUID
    var index: Int
    var count: Int
}

enum DownloadOfferResult: Equatable {
    case started(UUID)
    case busy
    case unavailable
}

struct OutboundFileQueue: Equatable {
    let deviceIP: String
    let batchID: UUID
    var total: Int {
        fileNames.count
    }

    let fileNames: [String]
    var pendingNames: ArraySlice<String> {
        fileNames.dropFirst(nextIndex - 1)
    }

    private var nextIndex = 1
    var activeTransferID: UUID?

    init(deviceIP: String, names: [String]) {
        self.deviceIP = deviceIP
        batchID = UUID()
        fileNames = names
    }

    mutating func takeNext() -> (name: String, index: Int)? {
        guard let name = pendingNames.first else { return nil }
        let index = nextIndex
        nextIndex += 1
        return (name, index)
    }

    mutating func retry(_ index: Int) {
        guard index > 0, index == nextIndex - 1 else { return }
        nextIndex = index
    }
}
