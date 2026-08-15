import AVFoundation
import Foundation

final class SegmentAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private let targetDuration: TimeInterval
    private let minimumFlushDuration: TimeInterval

    private var bytes = Data()
    private var captureSessionID = UUID()
    private var sequence: Int64 = 0
    private var segmentStartedAt = Date()
    private var sampleRate: Double = 0
    private var discontinuityPending = false

    init(targetDuration: TimeInterval = 10, minimumFlushDuration: TimeInterval = 1) {
        self.targetDuration = targetDuration
        self.minimumFlushDuration = minimumFlushDuration
    }

    func beginSession() {
        lock.withLock {
            bytes.removeAll(keepingCapacity: true)
            captureSessionID = UUID()
            sequence = 0
            segmentStartedAt = Date()
            sampleRate = 0
            discontinuityPending = false
        }
    }

    func markDiscontinuity() {
        lock.withLock { discontinuityPending = true }
    }

    func append(_ buffer: AVAudioPCMBuffer) -> [CapturedAudioSegment] {
        lock.withLock {
            guard let channels = buffer.floatChannelData else { return [] }

            let frameCount = Int(buffer.frameLength)
            let channelCount = max(Int(buffer.format.channelCount), 1)
            let currentRate = buffer.format.sampleRate
            if sampleRate == 0 { sampleRate = currentRate }

            var mono = Data(capacity: frameCount * MemoryLayout<Int16>.size)
            for frame in 0..<frameCount {
                var sum: Float = 0
                for channel in 0..<channelCount {
                    sum += channels[channel][frame]
                }
                let normalized = max(-1, min(1, sum / Float(channelCount)))
                var sample = Int16(normalized * Float(Int16.max)).littleEndian
                withUnsafeBytes(of: &sample) { mono.append(contentsOf: $0) }
            }
            bytes.append(mono)

            let targetByteCount = Int(sampleRate * targetDuration) * MemoryLayout<Int16>.size
            var completed: [CapturedAudioSegment] = []
            while targetByteCount > 0, bytes.count >= targetByteCount {
                let segmentData = bytes.prefix(targetByteCount)
                bytes.removeFirst(targetByteCount)
                let endedAt = segmentStartedAt.addingTimeInterval(targetDuration)
                completed.append(makeSegment(data: Data(segmentData), endedAt: endedAt))
                segmentStartedAt = endedAt
            }
            return completed
        }
    }

    func flush() -> CapturedAudioSegment? {
        lock.withLock {
            guard sampleRate > 0 else { return nil }
            let duration = Double(bytes.count / MemoryLayout<Int16>.size) / sampleRate
            guard duration >= minimumFlushDuration else {
                bytes.removeAll(keepingCapacity: true)
                return nil
            }
            let data = bytes
            bytes.removeAll(keepingCapacity: true)
            return makeSegment(data: data, endedAt: segmentStartedAt.addingTimeInterval(duration))
        }
    }

    private func makeSegment(data: Data, endedAt: Date) -> CapturedAudioSegment {
        defer {
            sequence += 1
            discontinuityPending = false
        }
        return CapturedAudioSegment(
            captureSessionID: captureSessionID,
            sequence: sequence,
            startedAt: segmentStartedAt,
            endedAt: endedAt,
            sampleRate: sampleRate,
            channelCount: 1,
            pcm16MonoData: data,
            audioSignal: signalDiagnostics(for: data),
            hasDiscontinuityBefore: discontinuityPending
        )
    }

    private func signalDiagnostics(for data: Data) -> AudioSignalDiagnostics {
        let sampleCount = data.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else {
            return AudioSignalDiagnostics(rmsDbFS: -120, peakDbFS: -120, clippedSampleFraction: 0)
        }

        var sumOfSquares = 0.0
        var peak = 0.0
        var clippedSamples = 0
        data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for index in stride(from: 0, to: sampleCount * 2, by: 2) {
                let raw = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                let normalized = min(1, abs(Double(Int16(bitPattern: raw))) / Double(Int16.max))
                sumOfSquares += normalized * normalized
                peak = max(peak, normalized)
                if normalized >= 0.98 { clippedSamples += 1 }
            }
        }

        let floor = 0.000_001
        return AudioSignalDiagnostics(
            rmsDbFS: 20 * log10(max(sqrt(sumOfSquares / Double(sampleCount)), floor)),
            peakDbFS: 20 * log10(max(peak, floor)),
            clippedSampleFraction: Double(clippedSamples) / Double(sampleCount)
        )
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
