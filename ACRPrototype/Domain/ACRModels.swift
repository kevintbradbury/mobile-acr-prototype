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
    let hasDiscontinuityBefore: Bool

    var duration: TimeInterval {
        guard sampleRate > 0 else { return 0 }
        return Double(pcm16MonoData.count / MemoryLayout<Int16>.size) / sampleRate
    }
}

struct AudioFingerprint: Sendable {
    let data: Data
    let algorithmVersion: String
    let audioDuration: TimeInterval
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
        }
    }
}

