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

struct RecognitionBackendCredentials: Sendable {
    let url: URL
    let token: String

    static func load() -> RecognitionBackendCredentials? {
        guard
            let host = Bundle.main.object(forInfoDictionaryKey: "RecognitionBackendHost") as? String,
            let path = Bundle.main.object(forInfoDictionaryKey: "RecognitionBackendPath") as? String,
            let token = Bundle.main.object(forInfoDictionaryKey: "RecognitionBackendToken") as? String,
            !host.isEmpty, !path.isEmpty, !token.isEmpty
        else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = components.url else { return nil }
        return RecognitionBackendCredentials(url: url, token: token)
    }
}

struct CloudflareRecognitionBackend: ACRBackendSubmitting, ACRBackendMetricsReading {
    let credentials: RecognitionBackendCredentials

    func submit(_ result: ACRRecognitionResult, idempotencyKey: UUID) async throws -> BackendReceipt {
        guard let match = result.matches.first else { throw ACRPrototypeError.persistence("Cannot deliver an empty recognition result.") }
        let body: [String: Any] = [
            "idempotencyKey": idempotencyKey.uuidString,
            "deviceId": "ios-poc",
            "result": ["title": match.title ?? "Unknown", "confidence": Double(match.score ?? 0) / 100]
        ]
        var request = URLRequest(url: credentials.url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ACRPrototypeError.persistence("Recognition backend returned a non-HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "<non-text response>"
            throw ACRPrototypeError.persistence("Recognition backend HTTP \(http.statusCode): \(body.prefix(300))")
        }
        return BackendReceipt(id: idempotencyKey.uuidString, acceptedAt: .now)
    }

    func fetchDeliveryMetrics() async throws -> BackendDeliveryMetrics {
        let metricsURL = credentials.url.deletingLastPathComponent().appendingPathComponent("metrics")
        var request = URLRequest(url: metricsURL)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ACRPrototypeError.persistence("Recognition backend metrics request failed.")
        }
        return try JSONDecoder().decode(BackendDeliveryMetrics.self, from: data)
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
