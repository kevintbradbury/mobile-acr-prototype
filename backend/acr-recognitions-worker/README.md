# ACR recognitions Worker

This Worker implements the iOS app's `POST /recognitions` contract. It stores each idempotency key in D1,
returns a stable duplicate response for repeats, and exposes the authoritative duplicate rate at `GET /metrics`.

## Provision and deploy

```bash
npm install
npx wrangler d1 create acr-recognitions
# Copy the returned database_id into wrangler.jsonc.
npx wrangler d1 execute acr-recognitions --remote --file=schema.sql
npx wrangler secret put RECOGNITIONS_API_TOKEN
npx wrangler deploy
```

The secret value must match the iOS `RECOGNITION_BACKEND_TOKEN` local setting. Never commit either secret.

## Verify idempotency

```bash
curl -i https://YOUR_WORKER.workers.dev/recognitions \
  -X POST \
  -H "Authorization: Bearer YOUR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"idempotencyKey":"11111111-1111-4111-8111-111111111111","deviceId":"ios-poc","result":{"title":"Test","confidence":0.98}}'

curl -H "Authorization: Bearer YOUR_TOKEN" https://YOUR_WORKER.workers.dev/metrics
```

Repeat the first request with the same key. It must return `duplicate: true`, and the metric then reports the duplicate rate.
