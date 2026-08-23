import Foundation
import OSLog
import SwiftUI

@MainActor
final class ACRViewModel: ObservableObject {
    private let recognitionLogger = Logger(subsystem: "com.example.ACRPrototype", category: "ACRCloud")
    @Published private(set) var captureState: CaptureLifecycleState = .idle
    @Published private(set) var queueRecords: [FingerprintQueueRecord] = []
    @Published private(set) var queueCount = 0
    @Published private(set) var lastError: String?
    let sessionHistory: CaptureSessionHistoryStore
    let recognitionMetrics: ACRCloudMetricsStore
    let deliveryStore: Phase3MockDeliveryStore

    private let captureService: AudioCapturing
    private let fingerprintGenerator: FingerprintGenerating
    private let queueRepository: FingerprintQueueRepository
    private let recognizer: ACRRecognizing

    init(
        captureService: AudioCapturing,
        fingerprintGenerator: FingerprintGenerating,
        queueRepository: FingerprintQueueRepository,
        recognizer: ACRRecognizing,
        backend: ACRBackendSubmitting? = nil
    ) {
        self.captureService = captureService
        self.fingerprintGenerator = fingerprintGenerator
        self.queueRepository = queueRepository
        self.recognizer = recognizer
        self.sessionHistory = CaptureSessionHistoryStore()
        self.recognitionMetrics = ACRCloudMetricsStore()
        self.deliveryStore = Phase3MockDeliveryStore(backend: backend)
        self.captureService.onStateChange = { [weak self] state in
            self?.captureState = state
            if case .failed(let message) = state {
                self?.sessionHistory.event(.failure, detail: message)
                self?.sessionHistory.end(reason: "Capture failed: \(message)")
            }
        }
        self.captureService.onDiagnosticEvent = { [weak self] kind, detail in
            self?.sessionHistory.event(kind, detail: detail)
        }
    }

    var isCapturing: Bool {
        if case .recording = captureState { return true }
        if case .interrupted = captureState { return true }
        return false
    }

    func toggleCapture() {
        Task {
            if isCapturing {
                stopCapture()
            } else {
                await startCapture()
            }
        }
    }

    func refreshQueue() async {
        do {
            async let records = queueRepository.recent(limit: 30)
            async let count = queueRepository.count()
            queueRecords = try await records
            queueCount = try await count
        } catch {
            lastError = error.localizedDescription
        }
    }

    func resumePendingDelivery() async {
        await deliveryStore.deliverPending()
        await deliveryStore.refreshBackendMetrics()
    }

    func toggleTerminationTestHold() {
        deliveryStore.setTerminationTestHold(!deliveryStore.isTerminationTestHoldEnabled)
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        captureService.setApplicationBackgrounded(phase == .background)
        if phase == .active {
            captureService.auditAfterForegrounding()
        }
        captureState = captureService.state
    }

    func dismissError() {
        lastError = nil
    }

    private func startCapture() async {
        lastError = nil
        captureState = .starting

        guard await captureService.requestPermission() else {
            captureState = .failed(ACRPrototypeError.microphonePermissionDenied.localizedDescription)
            return
        }

        do {
            try captureService.start { [weak self] segment in
                Task { await self?.persist(segment) }
            }
            sessionHistory.start()
            captureState = captureService.state
        } catch {
            lastError = error.localizedDescription
            captureState = .failed(error.localizedDescription)
        }
    }

    private func stopCapture() {
        do {
            try captureService.stop()
            sessionHistory.end(reason: "Stopped by user")
            captureState = captureService.state
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func persist(_ segment: CapturedAudioSegment) async {
        do {
            let fingerprint = try await fingerprintGenerator.makeFingerprint(from: segment)
            recognitionLogger.debug("fingerprintGenerated: sequence=\(segment.sequence, privacy: .public); bytes=\(fingerprint.data.count, privacy: .public); duration=\(segment.duration, privacy: .public)s; rmsDbFS=\(segment.audioSignal.rmsDbFS, privacy: .public); peakDbFS=\(segment.audioSignal.peakDbFS, privacy: .public); clippedPercent=\(segment.audioSignal.clippedSampleFraction * 100, privacy: .public); lowSignal=\(segment.audioSignal.isLowSignal, privacy: .public)")
            if let directRecognizer = recognizer as? ACRPCMRecognizing {
                await recognizeDirectPCM(directRecognizer, segment: segment, fingerprint: fingerprint)
            } else {
                await recognize(fingerprint, segment: segment)
            }
            try await queueRepository.enqueue(
                NewFingerprintQueueItem(
                    id: UUID(),
                    captureSessionID: segment.captureSessionID,
                    segmentSequence: segment.sequence,
                    segmentStartedAt: segment.startedAt,
                    segmentEndedAt: segment.endedAt,
                    hasDiscontinuityBefore: segment.hasDiscontinuityBefore,
                    fingerprint: fingerprint
                )
            )
            await refreshQueue()
        } catch {
            recognitionLogger.error("fingerprintFailed: sequence=\(segment.sequence, privacy: .public); error=\(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
        }
    }

    private func recognizeDirectPCM(
        _ directRecognizer: ACRPCMRecognizing,
        segment: CapturedAudioSegment,
        fingerprint: AudioFingerprint
    ) async {
        let startedAt = Date()
        do {
            let result = try await directRecognizer.recognizePCM(segment)
            let outcome: RecognitionAttemptOutcome = result.matches.isEmpty ? .rejected : .accepted
            recognitionMetrics.record(
                RecognitionAttemptRecord(
                    id: UUID(), timestamp: .now, captureSessionID: segment.captureSessionID,
                    segmentSequence: segment.sequence, audioDuration: segment.duration,
                    fingerprintByteCount: fingerprint.data.count, audioSignal: segment.audioSignal,
                    elapsedMs: Int(Date().timeIntervalSince(startedAt) * 1_000), outcome: outcome,
                    providerRequestID: result.providerRequestID,
                    detail: result.message ?? (outcome == .accepted ? "ACRCloud accepted direct PCM" : "ACRCloud returned no match")
                )
            )
            if outcome == .accepted {
                deliveryStore.enqueueAcceptedResult(result, sessionID: segment.captureSessionID, sequence: segment.sequence)
            }
            recognitionLogger.notice("directPCMRecognition\(outcome == .accepted ? "Accepted" : "Rejected", privacy: .public): sequence=\(segment.sequence, privacy: .public); status=\(result.statusCode, privacy: .public); matches=\(result.matches.count, privacy: .public); detail=\(result.message ?? "none", privacy: .public)")
        } catch {
            recognitionMetrics.record(
                RecognitionAttemptRecord(
                    id: UUID(), timestamp: .now, captureSessionID: segment.captureSessionID,
                    segmentSequence: segment.sequence, audioDuration: segment.duration,
                    fingerprintByteCount: fingerprint.data.count, audioSignal: segment.audioSignal,
                    elapsedMs: Int(Date().timeIntervalSince(startedAt) * 1_000), outcome: .failed,
                    providerRequestID: nil, detail: error.localizedDescription
                )
            )
            recognitionLogger.error("directPCMRecognitionFailed: sequence=\(segment.sequence, privacy: .public); error=\(error.localizedDescription, privacy: .public)")
        }
    }

    private func recognize(_ fingerprint: AudioFingerprint, segment: CapturedAudioSegment) async {
        let startedAt = Date()
        do {
            let result = try await recognizer.recognize(fingerprint: fingerprint.data)
            let outcome: RecognitionAttemptOutcome = result.matches.isEmpty ? .rejected : .accepted
            recognitionMetrics.record(
                RecognitionAttemptRecord(
                    id: UUID(), timestamp: .now, captureSessionID: segment.captureSessionID,
                    segmentSequence: segment.sequence, audioDuration: segment.duration,
                    fingerprintByteCount: fingerprint.data.count,
                    audioSignal: segment.audioSignal,
                    elapsedMs: Int(Date().timeIntervalSince(startedAt) * 1_000), outcome: outcome,
                    providerRequestID: result.providerRequestID,
                    detail: result.message ?? (outcome == .accepted ? "ACRCloud accepted fingerprint" : "ACRCloud returned no match")
                )
            )
            recognitionLogger.notice("recognition\(outcome == .accepted ? "Accepted" : "Rejected", privacy: .public): sequence=\(segment.sequence, privacy: .public); status=\(result.statusCode, privacy: .public); matches=\(result.matches.count, privacy: .public); elapsedMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000), privacy: .public); requestID=\(result.providerRequestID ?? "none", privacy: .public); detail=\(result.message ?? "none", privacy: .public)")
        } catch {
            recognitionMetrics.record(
                RecognitionAttemptRecord(
                    id: UUID(), timestamp: .now, captureSessionID: segment.captureSessionID,
                    segmentSequence: segment.sequence, audioDuration: segment.duration,
                    fingerprintByteCount: fingerprint.data.count,
                    audioSignal: segment.audioSignal,
                    elapsedMs: Int(Date().timeIntervalSince(startedAt) * 1_000), outcome: .failed,
                    providerRequestID: nil, detail: error.localizedDescription
                )
            )
            recognitionLogger.error("recognitionFailed: sequence=\(segment.sequence, privacy: .public); elapsedMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000), privacy: .public); error=\(error.localizedDescription, privacy: .public)")
        }
    }
}
