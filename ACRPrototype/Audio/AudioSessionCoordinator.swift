import AVFoundation
import Foundation

@MainActor
final class AudioSessionCoordinator {
    enum Event {
        case interrupted
        case interruptionEnded(shouldResume: Bool)
        case routeChanged(reason: String, route: String)
        case mediaServicesLost
        case mediaServicesReset
    }

    private let session = AVAudioSession.sharedInstance()
    private var observers: [NSObjectProtocol] = []
    var eventHandler: ((Event) -> Void)?

    init() {
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleInterruption(notification)
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
                let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason)?.diagnosticDescription ?? "unknown"
                let route = self?.session.currentRoute.inputs.map { "\($0.portType.rawValue): \($0.portName)" }.joined(separator: ", ") ?? "none"
                self?.eventHandler?(.routeChanged(reason: reason, route: route))
            }
        })

        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.eventHandler?(.mediaServicesLost) }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.eventHandler?(.mediaServicesReset)
            }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func activate() throws {
        try session.setCategory(
            .record,
            mode: .measurement,
            options: [.allowBluetoothHFP]
        )
        try session.setActive(true, options: [])

        guard session.isInputAvailable else {
            throw ACRPrototypeError.noInputRoute
        }
    }

    func deactivate() {
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func handleInterruption(_ notification: Notification) {
        guard
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else { return }

        switch type {
        case .began:
            eventHandler?(.interrupted)
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            eventHandler?(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
        @unknown default:
            eventHandler?(.interrupted)
        }
    }
}

private extension AVAudioSession.RouteChangeReason {
    var diagnosticDescription: String {
        switch self {
        case .newDeviceAvailable: return "newDeviceAvailable"
        case .oldDeviceUnavailable: return "oldDeviceUnavailable"
        case .categoryChange: return "categoryChange"
        case .override: return "override"
        case .wakeFromSleep: return "wakeFromSleep"
        case .noSuitableRouteForCategory: return "noSuitableRouteForCategory"
        case .routeConfigurationChange: return "routeConfigurationChange"
        @unknown default: return "unknown"
        }
    }
}
