import Foundation
import LANTransfer

struct JarvisTransferNotification: Equatable, Sendable {
    var identifier: String
    var body: String
}

/// One receive action becomes one notice. A multi-file batch waits until every
/// file has finished, while a failure is reported on its own.
struct JarvisTransferNotificationBatch {
    private struct Batch {
        var expected: Int
        var received = 0
        var finished = 0
        var announcedSuccess = false
    }

    private var batches: [UUID: Batch] = [:]
    private var seen: Set<UUID> = []

    static func incomingOffer(_ transfer: Transfer) -> JarvisTransferNotification? {
        guard transfer.direction == .upload, transfer.status == .pending else { return nil }
        return JarvisTransferNotification(
            identifier: incomingIdentifier(transfer),
            body: incomingBody(transfer)
        )
    }

    mutating func notices(for transfer: Transfer) -> [JarvisTransferNotification] {
        guard transfer.status == .completed || transfer.status == .failed else { return [] }
        guard seen.insert(transfer.id).inserted else { return [] }
        if transfer.status == .failed {
            return failure(transfer)
        }
        guard transfer.direction == .upload else { return [] }
        return received(transfer)
    }

    private mutating func failure(_ transfer: Transfer) -> [JarvisTransferNotification] {
        var notices = [
            JarvisTransferNotification(
                identifier: "transfer-failed-\(transfer.id.uuidString)",
                body: failedBody(transfer)
            )
        ]
        guard transfer.direction == .upload, let batchID = transfer.batchID, expectedCount(transfer) > 1 else {
            return notices
        }
        notices.append(contentsOf: advance(batchID, transfer: transfer, receivedFile: false))
        return notices
    }

    private mutating func received(_ transfer: Transfer) -> [JarvisTransferNotification] {
        let count = expectedCount(transfer)
        guard count > 1, let batchID = transfer.batchID else {
            return [
                JarvisTransferNotification(
                    identifier: "transfer-\(transfer.id.uuidString)",
                    body: singleReceivedBody(transfer)
                )
            ]
        }
        return advance(batchID, transfer: transfer, receivedFile: true)
    }

    private mutating func advance(
        _ batchID: UUID,
        transfer: Transfer,
        receivedFile: Bool
    ) -> [JarvisTransferNotification] {
        var batch = batches[batchID] ?? Batch(expected: expectedCount(transfer))
        batch.expected = max(batch.expected, expectedCount(transfer))
        batch.finished += 1
        if receivedFile {
            batch.received += 1
        }
        var notices: [JarvisTransferNotification] = []
        if batch.finished >= batch.expected, batch.received > 0, !batch.announcedSuccess {
            batch.announcedSuccess = true
            notices.append(
                JarvisTransferNotification(
                    identifier: "transfer-batch-\(batchID.uuidString)",
                    body: "已接收 \(batch.received) 个文件"
                )
            )
        }
        batches[batchID] = batch
        return notices
    }

    private static func incomingIdentifier(_ transfer: Transfer) -> String {
        if let batchID = transfer.batchID, (transfer.batchCount ?? 1) > 1 {
            return "incoming-offer-\(batchID.uuidString)"
        }
        return "incoming-offer-\(transfer.id.uuidString)"
    }

    private static func incomingBody(_ transfer: Transfer) -> String {
        if transfer.isText {
            return "收到一段文本"
        }
        if let count = transfer.batchCount, count > 1 {
            return "收到 \(count) 个文件"
        }
        let name = transfer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "收到一个文件" : "收到文件：\(name)"
    }

    private func expectedCount(_ transfer: Transfer) -> Int {
        max(transfer.batchCount ?? 1, 1)
    }

    private func singleReceivedBody(_ transfer: Transfer) -> String {
        if transfer.isText {
            return "已接收一段文本"
        }
        let name = transfer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "已接收一个文件" : "已接收：\(name)"
    }

    private func failedBody(_ transfer: Transfer) -> String {
        let action = transfer.direction == .upload ? "接收失败" : "发送失败"
        if transfer.isText {
            return action
        }
        let name = transfer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? action : "\(action)：\(name)"
    }
}
