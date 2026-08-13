import SwiftUI

@main
struct ACRPrototypeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel: ACRViewModel

    init() {
        let persistence = PersistenceController()
        let repository = CoreDataFingerprintQueueRepository(container: persistence.container)
        let generator = MockFingerprintGenerator()
        let audioSession = AudioSessionCoordinator()
        let capture = AudioCaptureService(sessionCoordinator: audioSession)

        _viewModel = StateObject(
            wrappedValue: ACRViewModel(
                captureService: capture,
                fingerprintGenerator: generator,
                queueRepository: repository
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .task { await viewModel.refreshQueue() }
        }
        .onChange(of: scenePhase) { newPhase in
            viewModel.scenePhaseChanged(newPhase)
        }
    }
}

