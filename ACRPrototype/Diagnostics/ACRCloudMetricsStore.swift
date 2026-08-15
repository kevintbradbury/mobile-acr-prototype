import Foundation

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
