// POST /learn/segments — a section's phrases, analysed word by word, from a
// cache shared by every reader.
//
// The cache is the point of running this on Cloudflare rather than per
// reader: a daf is the same daf for everyone, so it is analysed once and the
// answer kept in KV. What is kept is ONLY the annotations — {i, lemma, gloss,
// hint} per token, in segment order — never the tokens or the English that
// were sent. The key is a digest of exactly what decides the answer (prompt
// version, model, every segment's tokens and English), computed here from
// the request: a client cannot name a key, and a request with the right
// tokens but other "English" lands on a different key rather than poisoning
// the real one.
//
// Order of work, cheapest first, so the common case (a hit) costs one
// validation pass, one SHA-256 and one KV read: validate → digest → KV →
// (miss) rate limit → model → (all answered) KV write.

import {
  MAX_BODY_BYTES,
  PROMPT_VERSION,
  analyseAll,
  parseRequest,
  type ModelConfig,
  type ModelRunner,
  type Segment,
  type SegmentResult,
  type Word,
} from "./analyse.ts";
import { clientIp, type Limiter } from "./ratelimit.ts";

/** The slice of a KV namespace this module uses, so tests can fake it. */
export interface KvLike {
  get(key: string): Promise<string | null>;
  put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void>;
}

export interface SegmentsDeps {
  /** Null when no model is bound: the endpoint says so (503). */
  run: ModelRunner | null;
  config: ModelConfig;
  /** Null when no KV is bound: every request goes to the model. */
  cache: KvLike | null;
  limitAnalyse: Limiter;
  limitAny: Limiter;
}

/** What one cache entry holds. `w[n]` is segment n's words. */
interface CacheEntry {
  v: string;
  w: Word[][];
}

/** The cache key for a request's segments. Ids are not part of it: the same
 * words under another id are the same analysis. */
export async function cacheKey(config: ModelConfig, segments: Segment[]): Promise<string> {
  const canonical = JSON.stringify([PROMPT_VERSION, config.model, segments.map((s) => [s.tokens, s.english])]);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(canonical));
  const hex = [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
  return `learn:${PROMPT_VERSION}:${hex}`;
}

function json(value: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      // Shared content, but answered per request body: a POST is not cached
      // by anything in between anyway, and saying so costs nothing.
      "Cache-Control": "no-store",
      ...extra,
    },
  });
}

/** Reads a body no larger than [limit] bytes, or null. */
export async function readLimited(request: Request, limit: number): Promise<string | null> {
  const declared = Number(request.headers.get("Content-Length") ?? "0");
  if (declared > limit) return null;
  const buffer = await request.arrayBuffer();
  if (buffer.byteLength > limit) return null;
  return new TextDecoder().decode(buffer);
}

export async function learnSegments(request: Request, deps: SegmentsDeps): Promise<Response> {
  if (request.method !== "POST") {
    // POST only: it has a body, and a GET would let any page spend the
    // model's budget with an <img>.
    return new Response("use POST", { status: 405, headers: { Allow: "POST" } });
  }
  if (!deps.run) return json({ error: "learn mode is not configured on this server" }, 503);

  const ip = clientIp(request);
  if (!(await deps.limitAny.allow(ip))) return json({ error: "too many requests" }, 429, { "Retry-After": "60" });

  const body = await readLimited(request, MAX_BODY_BYTES);
  if (body === null) return json({ error: "request too large" }, 413);
  let raw: unknown;
  try {
    raw = JSON.parse(body);
  } catch {
    return json({ error: "bad JSON" }, 400);
  }
  const parsed = parseRequest(raw);
  if ("error" in parsed) return json({ error: parsed.error }, 400);
  const { segments, rejected } = parsed;

  const key = await cacheKey(deps.config, segments);
  const rejectedResults: SegmentResult[] = rejected.map((id) => ({ id, error: "not Hebrew text" }));

  if (deps.cache) {
    const hit = await readEntry(deps.cache, key, segments.length);
    if (hit) {
      return json({
        model: deps.config.model,
        cached: true,
        segments: [...segments.map((s, n) => ({ id: s.id, words: hit[n] })), ...rejectedResults],
      });
    }
  }

  if (!(await deps.limitAnalyse.allow(ip))) {
    return json({ error: "too many analyses; try again in a minute" }, 429, { "Retry-After": "60" });
  }

  const analysed = await analyseAll(deps.run, deps.config, segments);

  // Nothing at all: the model is there but not answering. Say so, rather than
  // returning a section in which no word happens to have anything to say.
  if (analysed.every((w) => w === null)) return json({ error: "the model did not answer" }, 502);

  // Cached only when complete. A partial answer cached would be partial for
  // every reader of this section, for good; uncached, the next reader's
  // request tries the missing chunks again.
  if (deps.cache && analysed.every((w) => w !== null)) {
    const entry: CacheEntry = { v: PROMPT_VERSION, w: analysed as Word[][] };
    try {
      await deps.cache.put(key, JSON.stringify(entry));
    } catch (err) {
      console.log(`learn: cache write failed: ${(err as Error).message}`);
    }
  }

  const results: SegmentResult[] = segments.map((s, n) => {
    const words = analysed[n];
    return words ? { id: s.id, words } : { id: s.id, error: "not analysed" };
  });
  return json({ model: deps.config.model, cached: false, segments: [...results, ...rejectedResults] });
}

async function readEntry(cache: KvLike, key: string, count: number): Promise<Word[][] | null> {
  try {
    const value = await cache.get(key);
    if (!value) return null;
    const entry = JSON.parse(value) as CacheEntry;
    if (entry.v !== PROMPT_VERSION || !Array.isArray(entry.w) || entry.w.length !== count) return null;
    return entry.w;
  } catch {
    return null;
  }
}

/** Reads the model configuration from the environment's variables. */
export function modelConfig(env: { LEARN_MODEL?: string; LEARN_MODEL_OPTIONS?: string }): ModelConfig {
  let options: Record<string, unknown> = {};
  if (env.LEARN_MODEL_OPTIONS) {
    try {
      const parsed = JSON.parse(env.LEARN_MODEL_OPTIONS);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) options = parsed;
    } catch {
      console.log("learn: LEARN_MODEL_OPTIONS is not a JSON object; ignored");
    }
  }
  const model = env.LEARN_MODEL || DEFAULT_MODEL;
  // Gemma 4 thinks before it answers unless told not to. Measured on Workers
  // AI (2026-11-19): with thinking it spent a 400-token budget reasoning and
  // returned no answer at all, and a six-phrase request ran past the ~80 s a
  // connection is held; without it, 100% of tokens placed at ~2 s a phrase.
  // Glossing against a supplied translation is recall, not deduction.
  if (!env.LEARN_MODEL_OPTIONS && model === DEFAULT_MODEL) options = { chat_template_kwargs: { enable_thinking: false } };
  return { model, options };
}

/**
 * The model used when LEARN_MODEL is not set. PROVISIONAL until benchmarked
 * on Workers AI (scripts/bench-learn-workers.py; docs/learn-flutter.md).
 *
 * Chosen by the evidence there is: in the SvelteKit benchmark the Gemma 4
 * family placed every token of every segment (100% coverage) at a fraction of
 * the latency of larger models, and size bought nothing. This is the Gemma 4
 * that Workers AI serves.
 */
export const DEFAULT_MODEL = "@cf/google/gemma-4-26b-a4b-it";
