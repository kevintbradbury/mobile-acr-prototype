import Foundation

@MainActor
protocol AudioCapturing: AnyObject {
    var state: CaptureLifecycleState { get }
    var onStateChange: ((CaptureLifecycleState) -> Void)? { get set }
    var onDiagnosticEvent: ((CaptureEventKind, String) -> Void)? { get set }
    func requestPermission() async -> Bool
    func start(onSegment: @escaping @Sendable (CapturedAudioSegment) -> Void) throws
    func stop() throws
    func setApplicationBackgrounded(_ isBackgrounded: Bool)
    func auditAfterForegrounding()
}

protocol FingerprintGenerating: Sendable {
    func makeFingerprint(from segment: CapturedAudioSegment) async throws -> AudioFingerprint
}

protocol FingerprintQueueRepository: Sendable {
    func enqueue(_ item: NewFingerprintQueueItem) async throws
    func recent(limit: Int) async throws -> [FingerprintQueueRecord]
    func count() async throws -> Int
}

protocol ACRRecognizing: Sendable {
    func recognize(fingerprint: Data) async throws -> ACRRecognitionResult
}

protocol ACRPCMRecognizing: Sendable {
    func recognizePCM(_ segment: CapturedAudioSegment) async throws -> ACRRecognitionResult
}

protocol ACRBackendSubmitting: Sendable {
    func submit(_ result: ACRRecognitionResult, idempotencyKey: UUID) async throws -> BackendReceipt
}

protocol ACRBackendMetricsReading: Sendable {
    func fetchDeliveryMetrics() async throws -> BackendDeliveryMetrics
}

struct ACRRecognitionResult: Codable, Sendable {
    let statusCode: Int
    let message: String?
    let providerRequestID: String?
    let matches: [ACRMatch]
}

struct ACRMatch: Codable, Sendable, Identifiable {
    let id: String
    let title: String?
    let artist: String?
    let score: Int?
}

struct BackendReceipt: Codable, Sendable {
    let id: String
    let acceptedAt: Date
}

struct BackendDeliveryMetrics: Codable, Sendable {
    let totalRequests: Int
    let duplicateRequests: Int
    let duplicateProcessingRate: Double
}
