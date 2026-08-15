import Foundation
import ACRCloudiOSSDK

struct ACRCloudCredentials: Sendable {
    let host: String
    let accessKey: String
    let accessSecret: String

    static func load() throws -> ACRCloudCredentials {
        guard
            let host = Bundle.main.object(forInfoDictionaryKey: "ACRCloudHost") as? String, !host.isEmpty,
            let accessKey = Bundle.main.object(forInfoDictionaryKey: "ACRCloudAccessKey") as? String, !accessKey.isEmpty,
            let accessSecret = Bundle.main.object(forInfoDictionaryKey: "ACRCloudAccessSecret") as? String, !accessSecret.isEmpty
        else { throw ACRPrototypeError.acrCloudNotConfigured }
        return ACRCloudCredentials(host: host, accessKey: accessKey, accessSecret: accessSecret)
    }
}

struct ACRCloudFingerprintGenerator: FingerprintGenerating {
    func makeFingerprint(from segment: CapturedAudioSegment) async throws -> AudioFingerprint {
        guard !segment.pcm16MonoData.isEmpty else { throw ACRPrototypeError.emptyFingerprint }
        guard let fingerprint = ACRCloudRecognition.get_fingerprint(
            segment.pcm16MonoData,
            sampleRate: UInt32(segment.sampleRate),
            nChannel: Int16(segment.channelCount)
        ), !fingerprint.isEmpty else { throw ACRPrototypeError.emptyFingerprint }
        return AudioFingerprint(data: fingerprint, algorithmVersion: "acrcloud-ios-sdk", audioDuration: segment.duration)
    }
}

struct ACRCloudRecognizer: ACRRecognizing, ACRPCMRecognizing {
    private let credentials: ACRCloudCredentials

    init(credentials: ACRCloudCredentials) {
        self.credentials = credentials
    }

    func recognize(fingerprint: Data) async throws -> ACRRecognitionResult {
        guard !fingerprint.isEmpty else { throw ACRPrototypeError.emptyFingerprint }
        let credentials = credentials
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let config = ACRCloudConfig()
                config.accessKey = credentials.accessKey
                config.accessSecret = credentials.accessSecret
                config.host = credentials.host
                config.protocol = "https"
                config.recMode = rec_mode_remote
                config.requestTimeout = 10
                guard let client = ACRCloudRecognition(config: config) else {
                    continuation.resume(throwing: ACRPrototypeError.persistence("ACRCloud recognition client could not be created."))
                    return
                }
                guard let rawResult = client.recognize_fp(fingerprint) else {
                    continuation.resume(throwing: ACRPrototypeError.emptyFingerprint)
                    return
                }
                do {
                    continuation.resume(returning: try Self.parse(rawResult))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func recognizePCM(_ segment: CapturedAudioSegment) async throws -> ACRRecognitionResult {
        let credentials = credentials
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                guard let pcm8k = ACRCloudRecognition.resample(
                    segment.pcm16MonoData,
                    sampleRate: UInt32(segment.sampleRate),
                    nChannel: Int16(segment.channelCount)
                ), !pcm8k.isEmpty else {
                    continuation.resume(throwing: ACRPrototypeError.emptyFingerprint)
                    return
                }
                let config = ACRCloudConfig()
                config.accessKey = credentials.accessKey
                config.accessSecret = credentials.accessSecret
                config.host = credentials.host
                config.protocol = "https"
                config.recMode = rec_mode_remote
                config.requestTimeout = 10
                guard let client = ACRCloudRecognition(config: config), let rawResult = client.recognize(pcm8k) else {
                    continuation.resume(throwing: ACRPrototypeError.persistence("ACRCloud direct PCM recognition could not be completed."))
                    return
                }
                do { continuation.resume(returning: try Self.parse(rawResult)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func parse(_ rawResult: String) throws -> ACRRecognitionResult {
        guard
            let data = rawResult.data(using: .utf8),
            let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let status = payload["status"] as? [String: Any]
        else { throw ACRPrototypeError.persistence("ACRCloud returned an unreadable response.") }

        let statusCode = status["code"] as? Int ?? -1
        let message = status["msg"] as? String
        let metadata = payload["metadata"] as? [String: Any]
        let music = metadata?["music"] as? [[String: Any]] ?? []
        let matches = music.compactMap { entry -> ACRMatch? in
            guard let id = entry["acrid"] as? String else { return nil }
            let artists = (entry["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ")
            return ACRMatch(id: id, title: entry["title"] as? String, artist: artists, score: entry["score"] as? Int)
        }
        return ACRRecognitionResult(statusCode: statusCode, message: message, providerRequestID: status["request_id"] as? String, matches: matches)
    }
}
