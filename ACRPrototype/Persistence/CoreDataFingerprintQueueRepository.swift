import CoreData
import CryptoKit
import Foundation

actor CoreDataFingerprintQueueRepository: FingerprintQueueRepository {
    private let container: NSPersistentContainer

    init(container: NSPersistentContainer) {
        self.container = container
    }

    func enqueue(_ item: NewFingerprintQueueItem) async throws {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        do {
            try await context.perform {
                let entity = QueuedFingerprintEntity(context: context)
                let now = Date()
                entity.id = item.id
                entity.captureSessionID = item.captureSessionID
                entity.segmentSequence = item.segmentSequence
                entity.segmentStartedAt = item.segmentStartedAt
                entity.segmentEndedAt = item.segmentEndedAt
                entity.hasDiscontinuityBefore = item.hasDiscontinuityBefore
                entity.createdAt = now
                entity.updatedAt = now
                entity.stateRaw = QueueItemState.pendingRecognition.rawValue
                entity.fingerprintData = item.fingerprint.data
                entity.fingerprintSHA256 = SHA256.hash(data: item.fingerprint.data)
                    .map { String(format: "%02x", $0) }
                    .joined()
                entity.fingerprintVersion = item.fingerprint.algorithmVersion
                entity.audioDurationMs = Int64(item.fingerprint.audioDuration * 1_000)
                entity.attemptCount = 0
                entity.nextAttemptAt = now
                try context.save()
            }
        } catch {
            throw ACRPrototypeError.persistence(error.localizedDescription)
        }
    }

    func recent(limit: Int) async throws -> [FingerprintQueueRecord] {
        let context = container.newBackgroundContext()
        return try await context.perform {
            let request = QueuedFingerprintEntity.fetchRequest()
            request.fetchLimit = limit
            request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
            return try context.fetch(request).map { entity in
                FingerprintQueueRecord(
                    id: entity.id,
                    captureSessionID: entity.captureSessionID,
                    segmentSequence: entity.segmentSequence,
                    createdAt: entity.createdAt,
                    state: QueueItemState(rawValue: entity.stateRaw) ?? .terminal,
                    audioDuration: Double(entity.audioDurationMs) / 1_000,
                    fingerprintByteCount: entity.fingerprintData.count
                )
            }
        }
    }

    func count() async throws -> Int {
        let context = container.newBackgroundContext()
        return try await context.perform {
            let request = NSFetchRequest<NSFetchRequestResult>(entityName: "QueuedFingerprintEntity")
            return try context.count(for: request)
        }
    }
}

