interface RecognitionRequest {
  idempotencyKey: string;
  deviceId: string;
  result: { title: string; confidence: number };
}

const maxRequestBytes = 16 * 1024;
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/health" && request.method === "GET") return Response.json({ ok: true });
    if (!(await isAuthorized(request, env.RECOGNITIONS_API_TOKEN))) {
      return Response.json({ error: "unauthorized" }, { status: 401 });
    }
    if (url.pathname === "/recognitions" && request.method === "POST") return handleRecognition(request, env);
    if (url.pathname === "/metrics" && request.method === "GET") return handleMetrics(env);
    return Response.json({ error: "not_found" }, { status: 404 });
  }
} satisfies ExportedHandler<Env>;

async function handleRecognition(request: Request, env: Env): Promise<Response> {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (contentLength > maxRequestBytes) return Response.json({ error: "payload_too_large" }, { status: 413 });

  let payload: RecognitionRequest;
  try { payload = await request.json<RecognitionRequest>(); }
  catch { return Response.json({ error: "invalid_json" }, { status: 400 }); }
  if (!isValidPayload(payload)) return Response.json({ error: "invalid_payload" }, { status: 400 });

  const now = new Date().toISOString();
  try {
    const insert = await env.RECOGNITIONS_DB.prepare(
      `INSERT OR IGNORE INTO recognitions
       (idempotency_key, device_id, title, confidence, payload_json, created_at)
       VALUES (?, ?, ?, ?, ?, ?)`
    ).bind(payload.idempotencyKey, payload.deviceId, payload.result.title, payload.result.confidence, JSON.stringify(payload), now).run();
    const duplicate = insert.meta.changes === 0;
    await env.RECOGNITIONS_DB.prepare(
      "INSERT INTO recognition_delivery_events (idempotency_key, outcome, created_at) VALUES (?, ?, ?)"
    ).bind(payload.idempotencyKey, duplicate ? "duplicate" : "accepted", now).run();
    console.log(JSON.stringify({ event: "recognition_delivery", idempotencyKey: payload.idempotencyKey, duplicate }));
    return Response.json({ idempotencyKey: payload.idempotencyKey, duplicate, acceptedAt: now }, { status: duplicate ? 200 : 201 });
  } catch (error) {
    console.error(JSON.stringify({ event: "recognition_delivery_error", error: errorMessage(error) }));
    return Response.json({ error: "storage_unavailable" }, { status: 503 });
  }
}

async function handleMetrics(env: Env): Promise<Response> {
  try {
    const row = await env.RECOGNITIONS_DB.prepare(
      "SELECT COUNT(*) AS totalRequests, SUM(CASE WHEN outcome = 'duplicate' THEN 1 ELSE 0 END) AS duplicateRequests FROM recognition_delivery_events"
    ).first<{ totalRequests: number; duplicateRequests: number | null }>();
    const totalRequests = row?.totalRequests ?? 0;
    const duplicateRequests = row?.duplicateRequests ?? 0;
    return Response.json({ totalRequests, duplicateRequests, duplicateProcessingRate: totalRequests === 0 ? 0 : duplicateRequests / totalRequests });
  } catch (error) {
    console.error(JSON.stringify({ event: "recognition_metrics_error", error: errorMessage(error) }));
    return Response.json({ error: "storage_unavailable" }, { status: 503 });
  }
}

function isValidPayload(value: RecognitionRequest): boolean {
  return uuidPattern.test(value?.idempotencyKey ?? "") &&
    typeof value.deviceId === "string" && value.deviceId.length > 0 && value.deviceId.length <= 128 &&
    typeof value.result?.title === "string" && value.result.title.length > 0 && value.result.title.length <= 512 &&
    typeof value.result?.confidence === "number" && Number.isFinite(value.result.confidence) && value.result.confidence >= 0 && value.result.confidence <= 1;
}

async function isAuthorized(request: Request, expectedToken: string): Promise<boolean> {
  const authorization = request.headers.get("authorization") ?? "";
  const prefix = "Bearer ";
  if (!authorization.startsWith(prefix)) return false;
  const received = new TextEncoder().encode(authorization.slice(prefix.length));
  const expected = new TextEncoder().encode(expectedToken);
  return received.byteLength === expected.byteLength && crypto.subtle.timingSafeEqual(received, expected);
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : "unknown_error";
}
