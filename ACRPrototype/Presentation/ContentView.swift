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

                    Text("Capture is divided into six-second segments. Each segment receives a mock fingerprint and is saved before future network processing.")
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

                Section("Phase boundary") {
                    Label("Fingerprinting: prototype SHA-256 mock", systemImage: "testtube.2")
                    Label("Recognition: not connected", systemImage: "cloud.slash")
                    Label("Backend delivery: not connected", systemImage: "arrow.up.circle.dotted")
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
