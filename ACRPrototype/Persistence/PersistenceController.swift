import CoreData
import Foundation

final class PersistenceController: @unchecked Sendable {
    let container: NSPersistentContainer

    init(inMemory: Bool = false) {
        container = NSPersistentContainer(
            name: "ACRQueue",
            managedObjectModel: Self.makeManagedObjectModel()
        )

        if inMemory {
            container.persistentStoreDescriptions.first?.url = URL(fileURLWithPath: "/dev/null")
        }

        container.persistentStoreDescriptions.forEach { description in
            description.setOption(true as NSNumber, forKey: NSMigratePersistentStoresAutomaticallyOption)
            description.setOption(true as NSNumber, forKey: NSInferMappingModelAutomaticallyOption)
            description.setOption(FileProtectionType.completeUntilFirstUserAuthentication as NSObject,
                                  forKey: NSPersistentStoreFileProtectionKey)
        }

        container.loadPersistentStores { _, error in
            if let error {
                // Prototype policy: keep the process alive so the UI can be extended
                // to expose store-unavailable state. Never delete the store here.
                assertionFailure("Core Data store failed to load: \(error)")
            }
        }

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    }

    private static func makeManagedObjectModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        let entity = NSEntityDescription()
        entity.name = "QueuedFingerprintEntity"
        entity.managedObjectClassName = NSStringFromClass(QueuedFingerprintEntity.self)

        func attribute(
            _ name: String,
            _ type: NSAttributeType,
            optional: Bool = false,
            defaultValue: Any? = nil
        ) -> NSAttributeDescription {
            let value = NSAttributeDescription()
            value.name = name
            value.attributeType = type
            value.isOptional = optional
            value.defaultValue = defaultValue
            return value
        }

        entity.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("captureSessionID", .UUIDAttributeType),
            attribute("segmentSequence", .integer64AttributeType),
            attribute("segmentStartedAt", .dateAttributeType),
            attribute("segmentEndedAt", .dateAttributeType),
            attribute("hasDiscontinuityBefore", .booleanAttributeType, defaultValue: false),
            attribute("createdAt", .dateAttributeType),
            attribute("updatedAt", .dateAttributeType),
            attribute("stateRaw", .stringAttributeType),
            attribute("fingerprintData", .binaryDataAttributeType),
            attribute("fingerprintSHA256", .stringAttributeType),
            attribute("fingerprintVersion", .stringAttributeType),
            attribute("audioDurationMs", .integer64AttributeType),
            attribute("attemptCount", .integer32AttributeType, defaultValue: 0),
            attribute("nextAttemptAt", .dateAttributeType)
        ]
        entity.uniquenessConstraints = [["id"], ["captureSessionID", "segmentSequence"]]
        model.entities = [entity]
        return model
    }
}

