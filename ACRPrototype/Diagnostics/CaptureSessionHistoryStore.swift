import Foundation

enum CaptureEventKind: String, Codable, CaseIterable, Sendable {
    case started, stopped, interruptionBegan, interruptionEnded, routeChanged
    case mediaServicesLost, mediaServicesReset, enteredBackground, enteredForeground
    case engineRestarted, unexpectedStop, inputGain, inputSource, failure
}

struct CaptureTimelineEvent: Identifiable, Codable, Sendable {
    let id: UUID
    let timestamp: Date
    let kind: CaptureEventKind
    let detail: String

    init(kind: CaptureEventKind, detail: String = "", timestamp: Date = .now) {
        id = UUID()
        self.timestamp = timestamp
        self.kind = kind
        self.detail = detail
    }
}

struct CaptureSessionRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let startedAt: Date
    var endedAt: Date?
    var endReason: String?
    var backgroundTransitions = 0
    var foregroundTransitions = 0
    var interruptionCount = 0
    var events: [CaptureTimelineEvent] = []

    var duration: TimeInterval { (endedAt ?? .now).timeIntervalSince(startedAt) }
}

@MainActor
final class CaptureSessionHistoryStore: ObservableObject {
    @Published private(set) var sessions: [CaptureSessionRecord] = []
    private let defaults: UserDefaults
    private let key = "captureSessionHistory.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let decoded = try? JSONDecoder().decode([CaptureSessionRecord].self, from: data) {
            sessions = decoded
        }
    }

    func start() {
        let record = CaptureSessionRecord(id: UUID(), startedAt: .now, events: [CaptureTimelineEvent(kind: .started, detail: "Capture started")])
        sessions.insert(record, at: 0)
        save()
    }

    func event(_ kind: CaptureEventKind, detail: String = "") {
        guard var session = sessions.first, session.endedAt == nil else { return }
        session.events.append(CaptureTimelineEvent(kind: kind, detail: detail))
        switch kind {
        case .enteredBackground: session.backgroundTransitions += 1
        case .enteredForeground: session.foregroundTransitions += 1
        case .interruptionBegan: session.interruptionCount += 1
        default: break
        }
        sessions[0] = session
        save()
    }

    func end(reason: String) {
        guard var session = sessions.first, session.endedAt == nil else { return }
        session.endedAt = .now
        session.endReason = reason
        session.events.append(CaptureTimelineEvent(kind: .stopped, detail: reason))
        sessions[0] = session
        sessions = Array(sessions.prefix(20))
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sessions) { defaults.set(data, forKey: key) }
    }
}
