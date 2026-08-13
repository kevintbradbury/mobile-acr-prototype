import Foundation
import SwiftUI

@MainActor
final class ACRViewModel: ObservableObject {
    @Published private(set) var captureState: CaptureLifecycleState = .idle
    @Published private(set) var queueRecords: [FingerprintQueueRecord] = []
    @Published private(set) var queueCount = 0
    @Published private(set) var lastError: String?
    let sessionHistory: CaptureSessionHistoryStore

    private let captureService: AudioCapturing
    private let fingerprintGenerator: FingerprintGenerating
    private let queueRepository: FingerprintQueueRepository

    init(
        captureService: AudioCapturing,
        fingerprintGenerator: FingerprintGenerating,
        queueRepository: FingerprintQueueRepository
    ) {
        self.captureService = captureService
        self.fingerprintGenerator = fingerprintGenerator
        self.queueRepository = queueRepository
        self.sessionHistory = CaptureSessionHistoryStore()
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
            lastError = error.localizedDescription
        }
    }
}
