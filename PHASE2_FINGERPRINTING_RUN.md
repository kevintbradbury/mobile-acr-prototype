# Phase 2 — ACRCloud fingerprinting run

**Run started:** 2026-08-15 13:36 EDT  
**Device:** Kevs 15 Pro  
**Historical segment duration:** 6 seconds  
**Current segment duration (from next build):** 10 seconds  
**Recognition provider:** ACRCloud iOS SDK

## Purpose

Measure real device fingerprint generation and ACRCloud recognition outcomes during a 15–20 minute capture session.

## Live summary

| Metric | Count / value |
| --- | --- |
| Recognition attempts | 77 |
| Accepted (match returned) | 0 |
| Rejected (no match) | 77 |
| Failed | 0 |
| Recognition latency | 334–1,221 ms (692 ms average) |
| Fingerprint payload size | 6,912–8,312 bytes |

## Observations

| Time | Segment | Outcome | ACRCloud status | Latency | Detail |
| --- | ---: | --- | ---: | ---: | --- |
| Before run start | 0 | Rejected | 1001 | 873 ms | No result |
| Before run start | 1 | Rejected | 1001 | 473 ms | No result |
| Before run start | 2 | Rejected | 1001 | 420 ms | No result |
| Before run start | 3 | Rejected | 1001 | 467 ms | No result |
| Before run start | 4 | Rejected | 1001 | 1,137 ms | No result |
| Before run start | 5 | Rejected | 1001 | 560 ms | No result |

## Interpretation notes

- `1001` is ACRCloud's valid “no recognition result” response, not a transport, SDK, or credential failure.
- The 7–8 KB payloads confirm the ACRCloud SDK (rather than the mock generator) is creating the submitted fingerprints.
- The capture duration was increased from 6 to 10 seconds for the next controlled music-recognition test.
- This log will be updated during the run with aggregate outcomes and any capture-restart diagnostics.

## Checkpoints

### 13:38 EDT — segments 0–34

- 35/35 fingerprints generated and submitted successfully.
- 35 rejected with ACRCloud status `1001` (no result); 0 accepted; 0 failed.
- Recognition latency: 334–1,221 ms; average 728 ms.
- Capture diagnostics observed one initial route-change restart before segment 0, then a foreground/background transition. No interruption, unexpected stop, or later engine restart was observed.

### Live checkpoint — segments 0–58

- 59/59 fingerprints generated and submitted successfully.
- 59 rejected with ACRCloud status `1001` (no result); 0 accepted; 0 failed.
- Recognition latency: 334–1,221 ms; average 722 ms.
- No interruptions or unexpected stops. One engine restart was observed during the initial route change.

### Continuing checkpoint — segments 0–65

- 66/66 fingerprints generated and submitted successfully.
- 66 rejected with ACRCloud status `1001` (no result); 0 accepted; 0 failed.
- Recognition latency remains 334–1,221 ms; average 722 ms.
- No interruptions or unexpected stops; no new engine restarts.

### Continuing checkpoint — segments 0–76

- 77/77 fingerprints generated and submitted successfully.
- 77 rejected with ACRCloud status `1001` (no result); 0 accepted; 0 failed.
- Recognition latency: 334–1,221 ms; average 692 ms.
- No interruptions, unexpected stops, or new engine restarts.

## Run 2 — pending

**Baseline captured:** 2026-08-15 14:03 EDT  
**Previous session's latest completed segment:** 278

The next user-initiated capture session will be recorded separately below. Its segment sequence is expected to begin at `0`.

### Results

- Recognition results observed for segments 11–18: 8 rejected with status `1001` (no result); 0 accepted; 0 failed.
- Observed latency: 971–1,213 ms.
- No interruption, unexpected-stop, or engine-restart diagnostic appeared in this sample.

## Run 3 — controlled 10-second music test

**Configuration:** 10-second capture segments; popular Taylor Swift track played from a nearby iPad speaker.

| Segments observed | Accepted | Rejected | Failed | Fingerprint payload | Recognition latency |
| --- | ---: | ---: | ---: | --- | --- |
| 0–3 | 0 | 4 | 0 | 11,888–12,624 bytes | 1,030–1,404 ms |

All four requests reached ACRCloud and returned status `1001` (no result). The larger 10-second fingerprints confirm the duration change is active; it did not produce a match in this sample.

### ACRCloud console verification

The project configuration was checked in the ACRCloud console after Run 3:

- Audio Source: **Recorded Audio**
- Audio Engine: **Audio Fingerprinting**
- Attached bucket: **ACRCloud Music**

The project configuration is therefore consistent with microphone-based commercial-music recognition. Further no-match investigation should focus on the recorded signal itself (level, clipping, and whether music is present in the captured buffer).

## Run 4 — signal-level diagnostic

**Configuration:** 10-second segments; nearby iPad music playback.

| Segment | RMS | Peak | Clipping | Outcome |
| ---: | --- | --- | ---: | --- |
| 0 | −60.9 dBFS | −33.5 dBFS | 0.00% | Rejected (`1001`) |
| 1 | −55.0 dBFS | −29.2 dBFS | 0.00% | Rejected (`1001`) |
| 2 | −53.3 dBFS | −31.6 dBFS | 0.00% | Rejected (`1001`) |

All measured segments fell below the app's −45 dBFS low-signal threshold. The recorded signal is quiet rather than clipped, providing a concrete explanation for the no-match results despite correct ACRCloud project configuration.

### Increased-playback follow-up

After raising playback volume, signal level improved progressively. Segments 9–12 reached −44.5, −40.8, −38.1, and −34.5 dBFS RMS respectively, with peaks from −21.7 to −13.6 dBFS and 0.00% clipping. All four were still rejected with `1001` (latency 1,320–1,658 ms).

The iOS audio session was also verified in code as `record` + `measurement` mode, which avoids voice-processing effects. The integration, project setup, segment duration, and measured input level are now all validated; subsequent tests should use an original release at its loudest/chorus section, as close to the microphone as practical.

## Fingerprint-path isolation test

For the same 10-second captured PCM segments, the existing generated-fingerprint request returned `1001`, while ACRCloud SDK direct-PCM recognition succeeded:

| Segment | Fingerprint route | Direct PCM route |
| ---: | --- | --- |
| 0 | Rejected (`1001`) | Success, 1 match |
| 1 | Rejected (`1001`) | Success, 2 matches |
| 2 | Rejected (`1001`) | Success, 1 match |

This isolates the defect to the app's custom PCM-to-fingerprint submission path. Direct SDK PCM recognition is the validated Phase 2 path.
