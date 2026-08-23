import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: ACRViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("Capture") {
                    HStack {
                        Label(viewModel.captureState.label, systemImage: captureIcon)
                        Spacer()
                        if viewModel.isCapturing {
                            Circle()
                                .fill(.red)
                                .frame(width: 10, height: 10)
                                .accessibilityLabel("Microphone active")
                        }
                    }

                    Button(viewModel.isCapturing ? "Stop capture" : "Start capture") {
                        viewModel.toggleCapture()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(viewModel.isCapturing ? .red : .accentColor)

                    Text("Capture is divided into ten-second segments. Audio is recognized with ACRCloud and accepted results enter the durable delivery outbox.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Durable queue (\(viewModel.queueCount))") {
                    if viewModel.queueRecords.isEmpty {
                        ContentUnavailableView(
                            "Queue is empty",
                            systemImage: "tray",
                            description: Text("Start capture and wait six seconds for the first item.")
                        )
                    } else {
                        ForEach(viewModel.queueRecords) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Segment \(item.segmentSequence)")
                                        .font(.headline)
                                    Spacer()
                                    Text(item.state.rawValue)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text("\(item.audioDuration, format: .number.precision(.fractionLength(1))) sec · \(item.fingerprintByteCount) fingerprint bytes")
                                    .font(.subheadline)
                                Text(item.createdAt, style: .time)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Session diagnostics") {
                    if viewModel.sessionHistory.sessions.isEmpty {
                        ContentUnavailableView("No sessions yet", systemImage: "waveform.path.ecg")
                    } else {
                        ForEach(viewModel.sessionHistory.sessions) { session in
                            DisclosureGroup {
                                ForEach(session.events) { event in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(event.kind.rawValue).font(.subheadline.weight(.medium))
                                        if !event.detail.isEmpty { Text(event.detail).font(.caption).foregroundStyle(.secondary) }
                                        Text(event.timestamp, format: .dateTime.hour().minute().second())
                                            .font(.caption2).foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 2)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(session.startedAt, format: .dateTime.month().day().hour().minute())
                                    Text("\(session.duration, format: .number.precision(.fractionLength(0))) sec · \(session.interruptionCount) interruptions · BG \(session.backgroundTransitions)/FG \(session.foregroundTransitions)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let reason = session.endReason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }

                Section("ACRCloud Phase 2 metrics") {
                    Text("Accepted \(viewModel.recognitionMetrics.acceptedCount) · Rejected \(viewModel.recognitionMetrics.rejectedCount) · Failed \(viewModel.recognitionMetrics.failedCount)")
                        .font(.subheadline)
                    Text("Acceptance rate: \(viewModel.recognitionMetrics.acceptanceRate, format: .percent.precision(.fractionLength(1)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if viewModel.recognitionMetrics.attempts.isEmpty {
                        Text("No recognition attempts yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.recognitionMetrics.attempts.prefix(20)) { attempt in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Segment \(attempt.segmentSequence) · \(attempt.outcome.rawValue.capitalized)")
                                    .font(.subheadline.weight(.medium))
                                Text("\(attempt.elapsedMs) ms · \(attempt.fingerprintByteCount) bytes · \(attempt.detail)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let audioSignal = attempt.audioSignal {
                                    Text(audioSignal.summary)
                                        .font(.caption)
                                        .foregroundStyle(audioSignal.isLowSignal ? .orange : .secondary)
                                }
                            }
                        }
                    }
                }

                Section("Phase 3 delivery outbox") {
                    Text("Queued \(viewModel.deliveryStore.queuedCount) · Delivered \(viewModel.deliveryStore.deliveredCount)")
                    if viewModel.deliveryStore.retryWaitingCount > 0 {
                        Text("\(viewModel.deliveryStore.retryWaitingCount) waiting for scheduled retry")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Duplicate processing: \(viewModel.deliveryStore.duplicateProcessingRate, format: .percent.precision(.fractionLength(1)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let metrics = viewModel.deliveryStore.backendMetrics {
                        Text("Worker metric: \(metrics.duplicateRequests) duplicates / \(metrics.totalRequests) requests")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let failure = viewModel.deliveryStore.lastDeliveryFailure {
                        Text("Last delivery error: \(failure)")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button(viewModel.deliveryStore.isTerminationTestHoldEnabled ? "Release test deliveries" : "Enable termination test hold") {
                        viewModel.toggleTerminationTestHold()
                    }
                    Text(viewModel.deliveryStore.isTerminationTestHoldEnabled
                         ? "Accepted results remain queued across relaunch until released."
                         : "Local adapter delivers accepted results immediately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Phase boundary") {
                    Label("Recognition: ACRCloud direct PCM", systemImage: "waveform.badge.mic")
                    Label("Delivery: authenticated Worker with persisted idempotency keys", systemImage: "arrow.up.circle")
                    Label("Recovery: lease, exponential retry, and background processing", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .navigationTitle("ACR Prototype")
            .refreshable { await viewModel.refreshQueue() }
            .alert("Prototype error", isPresented: errorIsPresented) {
                Button("OK") { viewModel.dismissError() }
            } message: {
                Text(viewModel.lastError ?? "Unknown error")
            }
        }
    }

    private var captureIcon: String {
        viewModel.isCapturing ? "waveform.circle.fill" : "waveform.circle"
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { viewModel.lastError != nil },
            set: { isPresented in
                if !isPresented { viewModel.dismissError() }
            }
        )
    }
}
