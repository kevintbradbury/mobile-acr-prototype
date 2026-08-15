import Foundation

enum CaptureLifecycleState: Equatable, Sendable {
    case idle
    case starting
    case recording(isBackgrounded: Bool)
    case interrupted
    case stopping
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .starting: return "Starting…"
        case .recording(let backgrounded):
            return backgrounded ? "Recording in background" : "Recording"
        case .interrupted: return "Interrupted"
        case .stopping: return "Stopping…"
        case .failed(let message): return "Failed: \(message)"
        }
    }
}

struct CapturedAudioSegment: Sendable {
    let captureSessionID: UUID
    let sequence: Int64
    let startedAt: Date
    let endedAt: Date
    let sampleRate: Double
    let channelCount: Int
    let pcm16MonoData: Data
    let audioSignal: AudioSignalDiagnostics
    let hasDiscontinuityBefore: Bool

    var duration: TimeInterval {
        guard sampleRate > 0 else { return 0 }
        return Double(pcm16MonoData.count / MemoryLayout<Int16>.size) / sampleRate
    }
}

struct AudioSignalDiagnostics: Codable, Sendable {
    let rmsDbFS: Double
    let peakDbFS: Double
    let clippedSampleFraction: Double

    var isLowSignal: Bool { rmsDbFS < -45 }

    var summary: String {
        String(
            format: "RMS %.1f dBFS · peak %.1f dBFS · clipped %.2f%%%@",
            rmsDbFS, peakDbFS, clippedSampleFraction * 100, isLowSignal ? " · low signal" : ""
        )
    }
}

struct AudioFingerprint: Sendable {
    let data: Data
    let algorithmVersion: String
    let audioDuration: TimeInterval
}

enum RecognitionAttemptOutcome: String, Codable, Sendable {
    case accepted
    case rejected
    case failed
}

struct RecognitionAttemptRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let timestamp: Date
    let captureSessionID: UUID
    let segmentSequence: Int64
    let audioDuration: TimeInterval
    let fingerprintByteCount: Int
    let audioSignal: AudioSignalDiagnostics?
    let elapsedMs: Int
    let outcome: RecognitionAttemptOutcome
    let providerRequestID: String?
    let detail: String
}

enum QueueItemState: String, Codable, Sendable {
    case pendingRecognition
    case pendingDelivery
    case retryWaiting
    case delivered
    case terminal
}

struct NewFingerprintQueueItem: Sendable {
    let id: UUID
    let captureSessionID: UUID
    let segmentSequence: Int64
    let segmentStartedAt: Date
    let segmentEndedAt: Date
    let hasDiscontinuityBefore: Bool
    let fingerprint: AudioFingerprint
}

struct FingerprintQueueRecord: Identifiable, Sendable {
    let id: UUID
    let captureSessionID: UUID
    let segmentSequence: Int64
    let createdAt: Date
    let state: QueueItemState
    let audioDuration: TimeInterval
    let fingerprintByteCount: Int
}

enum ACRPrototypeError: LocalizedError {
    case microphonePermissionDenied
    case noInputRoute
    case captureAlreadyRunning
    case captureNotRunning
    case emptyFingerprint
    case persistence(String)
    case acrCloudNotConfigured

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Microphone permission is required. Enable it in Settings."
        case .noInputRoute:
            return "No microphone input route is available."
        case .captureAlreadyRunning:
            return "Audio capture is already running."
        case .captureNotRunning:
            return "Audio capture is not running."
        case .emptyFingerprint:
            return "Fingerprint generation returned no data."
        case .persistence(let message):
            return "The local queue could not be saved: \(message)"
        case .acrCloudNotConfigured:
            return "ACRCloud is not configured. Add the XCFramework and local credentials before Phase 2 device testing."
        }
    }
}
