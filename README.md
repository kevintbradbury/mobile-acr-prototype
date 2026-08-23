# ACR Prototype

This Xcode project is the runnable foundation for the mobile ACR feature. Phase 1 capture diagnostics,
Phase 2 ACRCloud direct-PCM recognition, and the initial Phase 3 durable delivery proof are complete.

## Phase 1 scope

- SwiftUI application shell
- Microphone permission flow
- `AVAudioSession` configured for recording
- `AVAudioEngine` capture that remains active when the app backgrounds
- Six-second bounded PCM segments
- Mock SHA-256 fingerprint generation
- Core Data persistence before future network work
- Queue status UI
- App-owned protocols for replacing mocks with ACRCloud and REST implementations
- Persistent session diagnostics (last 20 sessions), timeline, recovery events, and OSLog output

The project intentionally does **not** include ACRCloud credentials, the proprietary SDK binary, a live backend URL, queue leasing, or retry/backoff behavior yet.

## Run it

1. Open `ACRPrototype.xcodeproj` in Xcode 16 or newer.
2. Select the `ACRPrototype` target and choose your development team.
3. Change the placeholder bundle identifier if needed.
4. Run on a physical iPhone. Background microphone behavior cannot be validated reliably in the simulator.
5. Tap **Start capture**, allow microphone access, then lock the screen or background the app.
6. Return to the app and verify that new six-second queue items continued to appear.

## Session diagnostics

The app retains the last 20 capture sessions with start/end times, duration, end reason,
background/foreground and interruption counts, and an expandable event timeline. It records
route details, media-services events, iOS's interruption-resume decision, foreground health
audits, and automatic restart attempts.

Stream diagnostics while testing on a device:

```bash
log stream --level debug --predicate 'subsystem == "com.example.ACRPrototype" && category == "AudioCapture"'
```

For background testing, leave capture backgrounded for 25+ minutes, return to the app, and
expand the latest session. `interruptionBegan` indicates a formal iOS interruption;
`routeChanged` or `mediaServicesLost` indicates an audio-system change; `unexpectedStop`
indicates the foreground health audit found the engine stopped or stalled.

## Phase 2: ACRCloud recognition

The app retains every recognition attempt locally: session and segment identity, fingerprint size,
provider request ID, accepted/rejected/failed outcome, error detail, and latency. Add the vendor
`ACRCloudiOSSDK.xcframework` in Xcode and supply the ACRCloud host/access-key/access-secret through
uncommitted local configuration; never commit those credentials. The Phase 2 metrics view is the source
for the device-test results report.

The microphone indicator remains visible while capture is active. Capture stops after force-quit, process termination, reboot, permission revocation, or unrecoverable audio-session failure.

## Remaining hardening

1. **Client durability:** outbox records are persisted before delivery, leased for 60 seconds while in flight,
   retried with capped exponential backoff, and scheduled through `BGTaskScheduler` when the app backgrounds.
2. **Backend idempotency:** the Worker must persist each `idempotencyKey` and return a stable result for repeats.
   This is the remaining requirement to measure duplicate processing below 0.1%.
3. **Device validation:** run controlled network-loss, authentication-failure, background, and force-quit tests;
   record results in `PHASE3_DELIVERY_RUN.md`.
