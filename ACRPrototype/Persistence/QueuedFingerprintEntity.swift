import CoreData
import Foundation

@objc(QueuedFingerprintEntity)
final class QueuedFingerprintEntity: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var captureSessionID: UUID
    @NSManaged var segmentSequence: Int64
    @NSManaged var segmentStartedAt: Date
    @NSManaged var segmentEndedAt: Date
    @NSManaged var hasDiscontinuityBefore: Bool
    @NSManaged var createdAt: Date
    @NSManaged var updatedAt: Date
    @NSManaged var stateRaw: String
    @NSManaged var fingerprintData: Data
    @NSManaged var fingerprintSHA256: String
    @NSManaged var fingerprintVersion: String
    @NSManaged var audioDurationMs: Int64
    @NSManaged var attemptCount: Int32
    @NSManaged var nextAttemptAt: Date
}

extension QueuedFingerprintEntity {
    @nonobjc class func fetchRequest() -> NSFetchRequest<QueuedFingerprintEntity> {
        NSFetchRequest<QueuedFingerprintEntity>(entityName: "QueuedFingerprintEntity")
    }
}

