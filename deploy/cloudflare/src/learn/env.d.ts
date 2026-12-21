// The Learn bindings, kept out of the generated worker-configuration.d.ts so
// `wrangler types` (which only sees what wrangler.jsonc declares) and other
// branches regenerating it do not fight over them. Every one is optional: a
// deployment without them serves the reader exactly as before, and the Learn
// endpoints answer 503 "not configured".
interface LearnEnv {
  /** Workers AI. */
  AI?: { run(model: string, inputs: Record<string, unknown>): Promise<unknown> };
  /** Shared analysis cache, and verified-token → anonymous-id for a few hours. */
  LEARN_CACHE?: KVNamespace;
  /** Synced progress (see src/learn/progress.ts for the schema; created on first use). */
  LEARN_DB?: D1Database;
  /** Optional rate-limiting binding for the model path. */
  LEARN_LIMITER?: { limit(options: { key: string }): Promise<{ success: boolean }> };
  /** Secret: the HMAC key that turns an account into an anonymous id. */
  LEARN_ID_SECRET?: string;
  /** Model id; default in src/learn/segments.ts (DEFAULT_MODEL). */
  LEARN_MODEL?: string;
  /** JSON object merged into every model call, e.g. {"response_format":{"type":"json_object"}}. */
  LEARN_MODEL_OPTIONS?: string;
}
