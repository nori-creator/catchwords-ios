/**
 * The app's server as one Supabase Edge Function: `POST /functions/v1/native-fn`.
 *
 * Same contract the iOS app had with the web server's `/api/native-fn` (web `src/routes/api.native-fn.ts`):
 * send `{ "fn": "generateCard", "data": { … } }` with `Authorization: Bearer <Supabase access token>`;
 * get `{ "result": … }`, or `{ "error": "…" }` with 400 / 401 / 403 / 404 / 429 / 500 / 503.
 * Only the functions listed in `NATIVE_FNS` can be called, and each checks the caller itself
 * (`requireSupabaseAuth`); the AI keys stay in this function's secrets and are never returned.
 */
import { runWithRequest } from "../shims/tanstack-start-server";
import { NATIVE_FNS, NATIVE_STREAM_FNS, publicMessage, statusForError } from "@/lib/native-fn";
import { reportServerError } from "@/lib/error-report";

declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void } | undefined;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

/**
 * 流して返す口（`NATIVE_STREAM_FNS`）の返事: 1行1つの JSON（`application/x-ndjson`）。途中の失敗は
 * `{ "t": "error" }` の1行にして閉じる（もう状態コードは送ってあるため）。アプリが読むのをやめたら列を閉じる。
 */
function ndjson(events: AsyncIterable<unknown>): Response {
  const enc = new TextEncoder();
  const it = events[Symbol.asyncIterator]();
  const stream = new ReadableStream<Uint8Array>({
    async pull(controller) {
      try {
        const { value, done } = await it.next();
        if (done) {
          controller.close();
          return;
        }
        controller.enqueue(enc.encode(JSON.stringify(value) + "\n"));
      } catch (e) {
        controller.enqueue(enc.encode(JSON.stringify({ t: "error", message: publicMessage(e) }) + "\n"));
        controller.close();
      }
    },
    async cancel() {
      await it.return?.(undefined);
    },
  });
  return new Response(stream, {
    status: 200,
    headers: { "Content-Type": "application/x-ndjson; charset=utf-8", "Cache-Control": "no-cache" },
  });
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return json({ error: "POST だけを受け付けます。" }, 405);
  let body: { fn?: unknown; data?: unknown };
  try {
    body = (await request.json()) as typeof body;
  } catch {
    return json({ error: "送った内容の形が違います。" }, 400);
  }
  const name = typeof body.fn === "string" ? body.fn : "";
  const load = Object.prototype.hasOwnProperty.call(NATIVE_FNS, name) ? NATIVE_FNS[name] : undefined;
  const loadStream = Object.prototype.hasOwnProperty.call(NATIVE_STREAM_FNS, name)
    ? NATIVE_STREAM_FNS[name]
    : undefined;
  if (!load && !loadStream) return json({ error: "その機能はありません。" }, 404);

  // Work that continues after the answer (`after-response.ts`, `background-task.ts`) is handed to the runtime.
  if (typeof EdgeRuntime !== "undefined") {
    (request as Request & { waitUntil?: (p: Promise<unknown>) => void }).waitUntil = (p) =>
      EdgeRuntime.waitUntil(p);
  }
  return runWithRequest(request, async () => {
    try {
      if (loadStream) {
        const fn = await loadStream();
        const out = await fn({ data: body.data });
        return ndjson(out.events);
      }
      const fn = await load!();
      const result = await fn({ data: body.data });
      return json({ result: result ?? null });
    } catch (e) {
      const status = statusForError(e);
      if (status >= 500) {
        console.warn(`[native-fn] ${name} failed: ${(e as Error)?.message}`);
        // To Sentry after the answer (`error-report.ts`): the app is not kept waiting for it.
        const sent = reportServerError(e, { fn: name, status }, { dsn: process.env.SENTRY_DSN || undefined });
        if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(sent);
      }
      return json({ error: publicMessage(e) }, status);
    }
  });
});
