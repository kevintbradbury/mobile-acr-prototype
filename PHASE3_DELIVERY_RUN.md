# Phase 3 — durable delivery run

**Run date:** 2026-08-15 EDT  
**Device:** Kevs 15 Pro  
**Backend:** `https://acr-recognitions.acr-mobile-poc.workers.dev/recognitions`

## Phase metric

Pass when forced app termination/relaunch loses zero queued fingerprints and duplicate processing stays below 0.1%.

## Termination/relaunch test

| Check | Result |
| --- | --- |
| Held recognitions created | 10 accepted results (segments 2–11) |
| App force-quit | Completed |
| Relaunch | Completed via Xcode |
| Post-relaunch outbox | Queued 20; Delivered 36 |
| Queued-record loss | 0 observed for the 10 held results |

The queued count includes a pre-existing retry backlog as well as the 10 held results. The preserved count after forced termination/relaunch demonstrates that the local persisted outbox survives app termination.

## Delivery attempt result

After releasing the hold, all 20 queued records were retried with their persisted idempotency keys. The initial Worker response was:

| HTTP status | Response | Effect |
| ---: | --- | --- |
| 401 | `{"error":"unauthorized"}` | Records remain queued; none are discarded |

### Authorization corrected — same queued records retried

After the local Worker token was corrected and the app redeployed, all 20 queued records received a successful 2xx response. The client logged one `deliveryAccepted` event per persisted idempotency key.

| Metric | Result |
| --- | --- |
| Retried queued records | 20 |
| Worker-accepted deliveries | 20 |
| Client-observed lost records | 0 |
| Client-observed duplicate deliveries | 0 |

## Current conclusion

- **Persistence / zero-loss:** passed for the observed held set (10/10 retained across force-quit and relaunch).
- **Backend delivery:** passed for the observed 20 queued records after authorization was corrected.
- **Duplicate metric:** not certifiable yet. The client reuses a persisted idempotency key on retry, but the Worker must persistently deduplicate that key and report duplicate handling before the `<0.1%` requirement can be measured end-to-end.

## Next verification

1. Confirm the app now reports `Queued 0` and `Delivered 56`.
2. Add Worker-side idempotency persistence and a duplicate-count metric, then repeat the force-quit test.

## Hardening added after the run

- A delivery lease is persisted before each network attempt; another app task will not repeat the item until the
  60-second lease expires.
- Retriable failures retain their error detail and schedule exponential retry delays of 30 seconds, 1 minute,
  2 minutes, and so on, capped at 1 hour.
- The app requests a network-connected `BGProcessingTask` when new delivery work arrives or a retry is scheduled.
  iOS controls the actual execution time; it is not a guarantee of immediate background delivery.
- New device tests should record lease expiry, retry count, scheduled retry state, and Worker duplicate count.

## Production idempotency backend

**Deployed:** 2026-08-21 EDT  
**Endpoint:** `https://acr-recognitions.acr-mobile-poc.workers.dev`

- The Worker is backed by Cloudflare D1 and persists each delivery's `idempotencyKey` under a unique primary key.
- A repeated key returns `200` with `duplicate: true`; first delivery returns `201`.
- `GET /metrics` is bearer-authenticated and reports `totalRequests`, `duplicateRequests`, and
  `duplicateProcessingRate`. Its production baseline was verified as `0 / 0` immediately after deployment.
- The iOS app now requests this endpoint on launch and after delivery, so the Phase 3 UI displays the
  authoritative Worker metric rather than a local estimate.
