import CryptoKit
import Foundation

struct MockFingerprintGenerator: FingerprintGenerating {
    func makeFingerprint(from segment: CapturedAudioSegment) async throws -> AudioFingerprint {
        guard !segment.pcm16MonoData.isEmpty else {
            throw ACRPrototypeError.emptyFingerprint
        }

        // This deterministic digest exercises durable queueing without pretending
        // to be an ACRCloud-compatible fingerprint.
        let digest = SHA256.hash(data: segment.pcm16MonoData)
        return AudioFingerprint(
            data: Data(digest),
            algorithmVersion: "prototype-sha256-v1",
            audioDuration: segment.duration
        )
    }
}

