import BackgroundTasks
import OSLog
import SwiftUI

@MainActor
final class BackgroundDeliveryScheduler {
    static let identifier = "com.example.ACRPrototype.delivery"
    private let logger = Logger(subsystem: "com.example.ACRPrototype", category: "BackgroundDelivery")
    private var deliveryHandler: (() async -> Void)?

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: nil) { [weak self] task in
            guard let processingTask = task as? BGProcessingTask else { return }
            processingTask.expirationHandler = { processingTask.setTaskCompleted(success: false) }
            Task { @MainActor [weak self] in
                await self?.deliveryHandler?()
                processingTask.setTaskCompleted(success: true)
            }
        }
    }

    func configure(deliveryHandler: @escaping () async -> Void) {
        self.deliveryHandler = deliveryHandler
    }

    func schedule() {
        let request = BGProcessingTaskRequest(identifier: Self.identifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date().addingTimeInterval(30)
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.debug("deliveryTaskScheduled")
        } catch {
            logger.error("deliveryTaskScheduleFailed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

@main
struct ACRPrototypeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel: ACRViewModel
    private let backgroundDelivery: BackgroundDeliveryScheduler

    init() {
        let backgroundDelivery = BackgroundDeliveryScheduler()
        let persistence = PersistenceController()
        let repository = CoreDataFingerprintQueueRepository(container: persistence.container)
        let generator: FingerprintGenerating
        let recognizer: ACRRecognizing
        let backend = RecognitionBackendCredentials.load().map { CloudflareRecognitionBackend(credentials: $0) }
        if let credentials = try? ACRCloudCredentials.load() {
            generator = ACRCloudFingerprintGenerator()
            recognizer = ACRCloudRecognizer(credentials: credentials)
        } else {
            generator = MockFingerprintGenerator()
            recognizer = UnconfiguredACRCloudRecognizer()
        }
        let audioSession = AudioSessionCoordinator()
        let capture = AudioCaptureService(sessionCoordinator: audioSession)

        let viewModel = ACRViewModel(
            captureService: capture,
            fingerprintGenerator: generator,
            queueRepository: repository,
            recognizer: recognizer,
            backend: backend
        )
        viewModel.deliveryStore.onPendingWork = { backgroundDelivery.schedule() }
        backgroundDelivery.configure { await viewModel.resumePendingDelivery() }
        self.backgroundDelivery = backgroundDelivery
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .task {
                    await viewModel.refreshQueue()
                    await viewModel.resumePendingDelivery()
                }
        }
        .onChange(of: scenePhase) { _, newValue in
            viewModel.scenePhaseChanged(newValue)
            if newValue == .background { backgroundDelivery.schedule() }
        }
    }
}

struct UnconfiguredACRCloudRecognizer: ACRRecognizing {
    func recognize(fingerprint: Data) async throws -> ACRRecognitionResult {
        throw ACRPrototypeError.acrCloudNotConfigured
    }
}
