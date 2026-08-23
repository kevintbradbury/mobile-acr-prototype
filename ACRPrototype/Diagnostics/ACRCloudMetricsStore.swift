import Foundation
import OSLog

@MainActor
final class ACRCloudMetricsStore: ObservableObject {
    @Published private(set) var attempts: [RecognitionAttemptRecord] = []
    private let defaults: UserDefaults
    private let key = "acrCloudRecognitionMetrics.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let decoded = try? JSONDecoder().decode([RecognitionAttemptRecord].self, from: data) {
            attempts = decoded
        }
    }

    var acceptedCount: Int { attempts.filter { $0.outcome == .accepted }.count }
    var rejectedCount: Int { attempts.filter { $0.outcome == .rejected }.count }
    var failedCount: Int { attempts.filter { $0.outcome == .failed }.count }
    var acceptanceRate: Double {
        let resolved = acceptedCount + rejectedCount
        return resolved == 0 ? 0 : Double(acceptedCount) / Double(resolved)
    }

    func record(_ attempt: RecognitionAttemptRecord) {
        attempts.insert(attempt, at: 0)
        attempts = Array(attempts.prefix(500))
        if let data = try? JSONEncoder().encode(attempts) { defaults.set(data, forKey: key) }
    }
}

@MainActor
final class Phase3MockDeliveryStore: ObservableObject {
    struct Record: Identifiable, Codable {
        enum State: String, Codable { case pending, delivered }
        let id: UUID
        let idempotencyKey: UUID
        let captureSessionID: UUID
        let segmentSequence: Int64
        let result: ACRRecognitionResult
        let createdAt: Date
        var state: State
        var deliveredAt: Date?
        var deliveryAttempts: Int
        var nextAttemptAt: Date?
        var leaseExpiresAt: Date?
        var lastFailure: String?
    }

    @Published private(set) var records: [Record] = []
    @Published private(set) var isTerminationTestHoldEnabled: Bool
    @Published private(set) var backendMetrics: BackendDeliveryMetrics?
    var onPendingWork: (() -> Void)?
    private let defaults: UserDefaults
    private let backend: ACRBackendSubmitting?
    private let logger = Logger(subsystem: "com.example.ACRPrototype", category: "Delivery")
    private let key = "phase3MockDeliveryOutbox.v1"
    private let holdKey = "phase3MockDeliveryHold.v1"

    init(defaults: UserDefaults = .standard, backend: ACRBackendSubmitting? = nil) {
        self.defaults = defaults
        self.backend = backend
        records = (try? defaults.data(forKey: key).flatMap { try JSONDecoder().decode([Record].self, from: $0) }) ?? []
        isTerminationTestHoldEnabled = defaults.bool(forKey: holdKey)
    }

    var queuedCount: Int { records.filter { $0.state == .pending }.count }
    var deliveredCount: Int { records.filter { $0.state == .delivered }.count }
    var retryWaitingCount: Int { records.filter { $0.state == .pending && ($0.nextAttemptAt ?? .distantPast) > .now }.count }
    var lastDeliveryFailure: String? { records.compactMap(\.lastFailure).first }
    // Worker-side idempotency metrics are authoritative.
    var duplicateProcessingRate: Double { backendMetrics?.duplicateProcessingRate ?? 0 }

    func enqueueAcceptedResult(_ result: ACRRecognitionResult, sessionID: UUID, sequence: Int64) {
        guard !records.contains(where: { $0.captureSessionID == sessionID && $0.segmentSequence == sequence }) else { return }
        records.append(Record(id: UUID(), idempotencyKey: UUID(), captureSessionID: sessionID,
                              segmentSequence: sequence, result: result, createdAt: .now,
                              state: .pending, deliveredAt: nil, deliveryAttempts: 0,
                              nextAttemptAt: .now, leaseExpiresAt: nil, lastFailure: nil))
        save()
        logger.debug("deliveryQueued: session=\(sessionID.uuidString, privacy: .public); sequence=\(sequence, privacy: .public)")
        onPendingWork?()
        Task { await deliverPending() }
    }

    func deliverPending() async {
        guard !isTerminationTestHoldEnabled else { return }
        let now = Date()
        let pendingIDs = records.filter {
            $0.state == .pending &&
            ($0.nextAttemptAt ?? .distantPast) <= now &&
            ($0.leaseExpiresAt ?? .distantPast) <= now
        }.map(\.id)
        for id in pendingIDs {
            guard let index = records.firstIndex(where: { $0.id == id }), records[index].state == .pending else { continue }
            records[index].deliveryAttempts += 1
            records[index].leaseExpiresAt = Date().addingTimeInterval(60)
            save()
            logger.debug("deliveryAttempt: idempotencyKey=\(self.records[index].idempotencyKey.uuidString, privacy: .public); attempt=\(self.records[index].deliveryAttempts, privacy: .public)")
            if let backend {
                do {
                    _ = try await backend.submit(records[index].result, idempotencyKey: records[index].idempotencyKey)
                } catch {
                    let retryDelay = Self.retryDelay(for: records[index].deliveryAttempts)
                    records[index].leaseExpiresAt = nil
                    records[index].nextAttemptAt = Date().addingTimeInterval(retryDelay)
                    records[index].lastFailure = error.localizedDescription
                    save()
                    onPendingWork?()
                    logger.error("deliveryFailed: idempotencyKey=\(self.records[index].idempotencyKey.uuidString, privacy: .public); retryInSeconds=\(retryDelay, privacy: .public); error=\(error.localizedDescription, privacy: .public)")
                    continue
                }
            }
            records[index].state = .delivered
            records[index].deliveredAt = .now
            records[index].leaseExpiresAt = nil
            records[index].nextAttemptAt = nil
            records[index].lastFailure = nil
            logger.notice("deliveryAccepted: idempotencyKey=\(self.records[index].idempotencyKey.uuidString, privacy: .public)")
        }
        save()
        await refreshBackendMetrics()
    }

    func refreshBackendMetrics() async {
        guard let metricsReader = backend as? ACRBackendMetricsReading else { return }
        do {
            backendMetrics = try await metricsReader.fetchDeliveryMetrics()
        } catch {
            logger.error("deliveryMetricsFailed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func setTerminationTestHold(_ enabled: Bool) {
        isTerminationTestHoldEnabled = enabled
        defaults.set(enabled, forKey: holdKey)
        if !enabled { Task { await deliverPending() } }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: key) }
    }

    private static func retryDelay(for attempt: Int) -> TimeInterval {
        // 30 seconds, 1 minute, 2 minutes … capped at 1 hour.
        min(3_600, 30 * pow(2, Double(max(0, attempt - 1))))
    }
}
