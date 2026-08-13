import AVFoundation

enum CaptureHealthMonitor {
    static func issue(for engine: AVAudioEngine?) -> String? {
        guard let engine else { return "Audio engine is unavailable" }
        return engine.isRunning ? nil : "Audio engine stopped while capture was expected to be active"
    }
}
