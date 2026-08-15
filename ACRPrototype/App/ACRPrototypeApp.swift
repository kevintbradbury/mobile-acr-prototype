import SwiftUI

@main
struct ACRPrototypeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel: ACRViewModel

    init() {
        let persistence = PersistenceController()
        let repository = CoreDataFingerprintQueueRepository(container: persistence.container)
        let generator: FingerprintGenerating
        let recognizer: ACRRecognizing
        if let credentials = try? ACRCloudCredentials.load() {
            generator = ACRCloudFingerprintGenerator()
            recognizer = ACRCloudRecognizer(credentials: credentials)
        } else {
            generator = MockFingerprintGenerator()
            recognizer = UnconfiguredACRCloudRecognizer()
        }
        let audioSession = AudioSessionCoordinator()
        let capture = AudioCaptureService(sessionCoordinator: audioSession)

        _viewModel = StateObject(
            wrappedValue: ACRViewModel(
                captureService: capture,
                fingerprintGenerator: generator,
                queueRepository: repository,
                recognizer: recognizer
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .task { await viewModel.refreshQueue() }
        }
        .onChange(of: scenePhase) { _, newValue in
            viewModel.scenePhaseChanged(newValue)
        }
    }
}

struct UnconfiguredACRCloudRecognizer: ACRRecognizing {
    func recognize(fingerprint: Data) async throws -> ACRRecognitionResult {
        throw ACRPrototypeError.acrCloudNotConfigured
    }
}
