import AVFoundation
import Foundation
import OSLog

@MainActor
final class AudioCaptureService: AudioCapturing {
    private let sessionCoordinator: AudioSessionCoordinator
    private let accumulator: SegmentAccumulator
    private var engine: AVAudioEngine?
    private var segmentHandler: (@Sendable (CapturedAudioSegment) -> Void)?
    private var shouldResumeAfterInterruption = false
    private var isBackgrounded = false

    private(set) var state: CaptureLifecycleState = .idle {
        didSet { onStateChange?(state) }
    }
    var onStateChange: ((CaptureLifecycleState) -> Void)?
    var onDiagnosticEvent: ((CaptureEventKind, String) -> Void)?
    private let logger = Logger(subsystem: "com.example.ACRPrototype", category: "AudioCapture")

    init(
        sessionCoordinator: AudioSessionCoordinator,
        accumulator: SegmentAccumulator = SegmentAccumulator()
    ) {
        self.sessionCoordinator = sessionCoordinator
        self.accumulator = accumulator
        sessionCoordinator.eventHandler = { [weak self] event in
            self?.handle(event)
        }
    }

    func requestPermission() async -> Bool {
        await sessionCoordinator.requestPermission()
    }

    func start(onSegment: @escaping @Sendable (CapturedAudioSegment) -> Void) throws {
        guard engine == nil else { throw ACRPrototypeError.captureAlreadyRunning }

        state = .starting
        do {
            try sessionCoordinator.activate()
            diagnostic(.inputGain, sessionCoordinator.inputGainDiagnostic)
            diagnostic(.inputSource, sessionCoordinator.inputSourceDiagnostic)
            accumulator.beginSession()
            segmentHandler = onSegment
            try startEngine()
            diagnostic(.started, "AVAudioEngine started")
            state = .recording(isBackgrounded: isBackgrounded)
        } catch {
            sessionCoordinator.deactivate()
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    func stop() throws {
        // An interruption stops the engine but the logical capture remains active
        // until the user stops it or policy-approved resumption succeeds.
        guard segmentHandler != nil else { throw ACRPrototypeError.captureNotRunning }
        state = .stopping
        stopEngine(flush: true)
        sessionCoordinator.deactivate()
        segmentHandler = nil
        shouldResumeAfterInterruption = false
        diagnostic(.stopped, "Stopped by user")
        state = .idle
    }

    func setApplicationBackgrounded(_ isBackgrounded: Bool) {
        self.isBackgrounded = isBackgrounded
        if case .recording = state {
            state = .recording(isBackgrounded: isBackgrounded)
        }
        diagnostic(isBackgrounded ? .enteredBackground : .enteredForeground, isBackgrounded ? "Application entered background" : "Application entered foreground")
    }

    func auditAfterForegrounding() {
        guard segmentHandler != nil else { return }
        if let issue = CaptureHealthMonitor.issue(for: engine) {
            diagnostic(.unexpectedStop, issue)
            do {
                stopEngine(flush: true)
                try sessionCoordinator.activate()
                try startEngine()
                state = .recording(isBackgrounded: false)
                diagnostic(.engineRestarted, "Foreground health check restarted AVAudioEngine")
            } catch {
                state = .failed(error.localizedDescription)
                diagnostic(.failure, error.localizedDescription)
            }
        }
    }

    private func startEngine() throws {
        let newEngine = AVAudioEngine()
        let input = newEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw ACRPrototypeError.noInputRoute
        }

        let accumulator = self.accumulator
        let handler = self.segmentHandler
        input.installTap(onBus: 0, bufferSize: 2_048, format: format) { buffer, _ in
            let segments = accumulator.append(buffer)
            guard let handler else { return }
            segments.forEach(handler)
        }

        newEngine.prepare()
        try newEngine.start()
        engine = newEngine
    }

    private func stopEngine(flush: Bool) {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil

        if flush, let segment = accumulator.flush() {
            segmentHandler?(segment)
        }
    }

    private func handle(_ event: AudioSessionCoordinator.Event) {
        switch event {
        case .interrupted:
            guard engine != nil else { return }
            shouldResumeAfterInterruption = true
            accumulator.markDiscontinuity()
            stopEngine(flush: true)
            state = .interrupted
            diagnostic(.interruptionBegan, "Audio session interruption began")

        case .interruptionEnded(let systemAllowsResume):
            diagnostic(.interruptionEnded, "iOS shouldResume=\(systemAllowsResume)")
            guard shouldResumeAfterInterruption else {
                diagnostic(.failure, "Interruption ended, but no interrupted capture session was awaiting recovery")
                return
            }
            guard systemAllowsResume else {
                diagnostic(.failure, "iOS did not permit automatic interruption recovery")
                return
            }
            do {
                diagnostic(.engineRestarted, "Attempting interruption recovery: activating audio session")
                try sessionCoordinator.activate()
                diagnostic(.engineRestarted, "Audio session activated; starting AVAudioEngine")
                try startEngine()
                shouldResumeAfterInterruption = false
                state = .recording(isBackgrounded: isBackgrounded)
                diagnostic(.engineRestarted, "Engine restarted after interruption")
            } catch {
                state = .failed(error.localizedDescription)
                diagnostic(.failure, "Interruption recovery failed: \(error.localizedDescription)")
            }

        case .routeChanged(let reason, let route):
            diagnostic(.routeChanged, "reason=\(reason); input=\(route)")
            guard engine != nil else { return }
            accumulator.markDiscontinuity()
            stopEngine(flush: true)
            do {
                try sessionCoordinator.activate()
                try startEngine()
                state = .recording(isBackgrounded: isBackgrounded)
                diagnostic(.engineRestarted, "Engine restarted after route change")
            } catch {
                state = .failed(error.localizedDescription)
            }

        case .mediaServicesLost:
            diagnostic(.mediaServicesLost, "Media services were lost")

        case .mediaServicesReset:
            diagnostic(.mediaServicesReset, "Media services were reset")
            guard engine != nil || shouldResumeAfterInterruption else { return }
            accumulator.markDiscontinuity()
            stopEngine(flush: true)
            do {
                try sessionCoordinator.activate()
                try startEngine()
                state = .recording(isBackgrounded: isBackgrounded)
                diagnostic(.engineRestarted, "Engine restarted after media-services reset")
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    private func diagnostic(_ kind: CaptureEventKind, _ detail: String) {
        logger.debug("\(kind.rawValue, privacy: .public): \(detail, privacy: .public)")
        onDiagnosticEvent?(kind, detail)
    }
}
