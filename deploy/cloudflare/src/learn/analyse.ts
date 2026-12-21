// Word-by-word analysis for the reader's Learn mode: the request contract,
// the prompt, and everything that stands between a model's answer and what
// may be shown or stored.
//
// A port of proxy/learn.go from the SvelteKit app, with its lessons kept:
//
//   - The CLIENT tokenises. The model only annotates positions in an array
//     the client already holds ({i, lemma, gloss, hint}), so what the reader
//     draws is always the publisher's own words in the publisher's order. A
//     model that hallucinates costs a wrong gloss, never a wrong word.
//   - The worked example in the prompt is load-bearing. Without it Gemma
//     answered three or more segments with {"segments":[]}: valid, empty and
//     indistinguishable from success.
//   - An answer about none of the requested segments is a FAILURE, not a
//     section with nothing to say. On screen the two look exactly alike.
//   - Six phrases per model call, a few calls at once: one prompt per daf
//     loses count, and bigger chunks dropped segments in the benchmark.
//
// Kept free of Workers-only globals so it can be tested with plain Node.

/** Bumped whenever the prompt or the sanitising changes what an answer means:
 * it is part of the cache key, so old entries simply stop being found. */
export const PROMPT_VERSION = "learn-1";

/** Six, measured (docs/learn.md in the SvelteKit tree, and scripts/bench-learn.ts). */
export const CHUNK_SEGMENTS = 6;

/**
 * And at most this many tokens per call, however few phrases that is. Each
 * token's answer is some 30-35 output tokens, so 80 tokens fit well inside
 * MAX_OUTPUT_TOKENS. A chunk the model is cut off in mid-answer fails as a
 * whole, and a failed chunk is not cached, so it would fail for everyone.
 */
export const CHUNK_TOKENS = 80;
export const MAX_OUTPUT_TOKENS = 4096;
export const CHUNK_CONCURRENCY = 4;

// ── Request limits ──────────────────────────────────────────────────────────
// Native clients send no Origin, so these, the Hebrew check and the rate
// limits are the whole of the abuse protection. Each chunk is one model call
// (a subrequest), so the caps also bound the calls one invocation makes: a
// chunk closes before it passes CHUNK_TOKENS, so it averages more than half
// of that, and MAX_REQUEST_TOKENS / (CHUNK_TOKENS / 2) = 30 calls at worst,
// inside the 50 a Free plan invocation gets (a usual section is a handful).
// The client splits a long section into several posts.
export const MAX_BODY_BYTES = 64 * 1024;
export const MAX_SEGMENTS = 48;
export const MAX_TOKENS = 60;
export const MAX_REQUEST_TOKENS = 1200;
export const MAX_TOKEN_CHARS = 40;
export const MAX_ENGLISH_CHARS = 600;
export const MAX_ID_CHARS = 64;

/** What a gloss, a hint and a lemma may be at most, once sanitised. A gloss
 * is a few words; anything longer is a model pasting the translation into
 * the field, and that must not reach the shared cache. */
export const MAX_GLOSS_CHARS = 40;
export const MAX_HINT_CHARS = 40;
export const MAX_LEMMA_CHARS = 24;

export interface Segment {
  id: string;
  tokens: string[];
  english: string;
}

/** One annotated position. The only shape that is ever returned or stored. */
export interface Word {
  i: number;
  lemma: string;
  gloss: string;
  hint: string;
}

export type SegmentResult = { id: string; words: Word[] } | { id: string; error: string };

// ── Validating what the client sent ─────────────────────────────────────────

/** Hebrew letters, which a real token must contain at least one of. */
const LETTER = /[א-ת]/;

/**
 * Every character a printed Hebrew/Aramaic token is made of.
 *
 * Measured against the publisher's pointed `<original>` text and the Vilna
 * page's `<w>` words (a quarter of a million tokens): the Hebrew block
 * (points, cantillation, maqaf, geresh, gershayim), the presentation forms
 * some older files spell letters with (U+FB1D–FB4F), and the punctuation and
 * digits that stand among them. What is left out is Latin letters, which is
 * what a request smuggling English prose through this endpoint would need.
 */
const TOKEN = /^[֑-״יִ-ﭏ.,:;!?'"()[\]{}\-–—*·‘’“”„0-9]+$/u;

export function isHebrewToken(token: string): boolean {
  return token.length > 0 && token.length <= MAX_TOKEN_CHARS && TOKEN.test(token);
}

/**
 * Whether a segment looks like a phrase of Hebrew or Aramaic: every token
 * well formed, and most of them containing a letter (a phrase can end in a
 * bare colon, but a phrase of only punctuation is not something to analyse).
 */
export function isHebrewSegment(tokens: string[]): boolean {
  if (tokens.length === 0 || tokens.length > MAX_TOKENS) return false;
  let letters = 0;
  for (const t of tokens) {
    if (!isHebrewToken(t)) return false;
    if (LETTER.test(t)) letters++;
  }
  return letters * 2 >= tokens.length;
}

export type Parsed = { segments: Segment[]; rejected: string[] } | { error: string };

/** Validates a request body already decoded from JSON. */
export function parseRequest(raw: unknown): Parsed {
  if (!raw || typeof raw !== "object") return { error: "body must be an object" };
  const list = (raw as { segments?: unknown }).segments;
  if (!Array.isArray(list) || list.length === 0) return { error: "segments must be a non-empty array" };
  if (list.length > MAX_SEGMENTS) return { error: `at most ${MAX_SEGMENTS} segments per request` };

  const segments: Segment[] = [];
  const rejected: string[] = [];
  const ids = new Set<string>();
  for (const item of list) {
    if (!item || typeof item !== "object") return { error: "segment must be an object" };
    const { id, tokens, english } = item as Record<string, unknown>;
    if (typeof id !== "string" || id.length === 0 || id.length > MAX_ID_CHARS) return { error: "bad segment id" };
    if (ids.has(id)) return { error: "duplicate segment id" };
    ids.add(id);
    if (english !== undefined && (typeof english !== "string" || english.length > MAX_ENGLISH_CHARS)) {
      return { error: "bad english" };
    }
    if (!Array.isArray(tokens) || !tokens.every((t) => typeof t === "string") || !isHebrewSegment(tokens as string[])) {
      rejected.push(id);
      continue;
    }
    segments.push({ id, tokens: tokens as string[], english: ((english as string | undefined) ?? "").trim() });
  }
  if (segments.reduce((n, s) => n + s.tokens.length, 0) > MAX_REQUEST_TOKENS) return { error: `at most ${MAX_REQUEST_TOKENS} tokens per request` };
  // Mostly not Hebrew: not a reader, and not worth a reply per segment.
  if (segments.length === 0 || rejected.length > segments.length) return { error: "segments are not Hebrew text" };
  return { segments, rejected };
}

// ── The prompt ───────────────────────────────────────────────────────────────
// Kept in step with scripts/bench-learn-workers.py by hand: the benchmark is
// worthless if it measures a prompt the Worker does not send.

export const SYSTEM_PROMPT = `You are a Biblical and Rabbinic Hebrew/Aramaic reading tutor.
You are given phrases already split into numbered tokens, plus a published English translation of each phrase.
For every token of every segment, return:
- "lemma": the dictionary form in unpointed Hebrew letters (verbs as the 3ms perfect form, nouns singular absolute). Strip inseparable prefixes (ו ב כ ל מ ה ש) from the lemma but keep the token itself untouched.
- "gloss": a short English gloss for that token in this context, 1-4 words, drawn from the published translation wherever it fits.
- "hint": 1-2 words that point at the meaning without giving it - a category, a related English word, or the sense of the prefix.
Rules:
- Answer every segment you were given, in the order given, and give exactly one entry per token, with "i" equal to the token's number.
- Never merge, split, reorder or skip tokens or segments.
- For a token that is only punctuation or a bare particle with no English of its own, use an empty gloss.
Reply with JSON only, no prose and no code fences.`;

// The worked example, sent as a turn that already happened. NOT decoration:
// see the header. It is the first thing to restore if anyone trims the prompt.
export const EXAMPLE_REQUEST = `Segment id: x1
Published translation: And Hashem said to Moshe
Tokens:
  0. וַיֹּאמֶר
  1. ה׳
  2. אֶל־
  3. מֹשֶׁה

Segment id: x2
Published translation: Rabbi Yehudah said
Tokens:
  0. אָמַר
  1. רַבִּי
  2. יְהוּדָה
`;

export const EXAMPLE_RESPONSE =
  `{"segments":[` +
  `{"id":"x1","words":[` +
  `{"i":0,"lemma":"אמר","gloss":"and he said","hint":"a verb of speech"},` +
  `{"i":1,"lemma":"ה","gloss":"Hashem","hint":"the Name"},` +
  `{"i":2,"lemma":"אל","gloss":"to","hint":"direction"},` +
  `{"i":3,"lemma":"משה","gloss":"Moshe","hint":"a name"}]},` +
  `{"id":"x2","words":[` +
  `{"i":0,"lemma":"אמר","gloss":"said","hint":"a verb of speech"},` +
  `{"i":1,"lemma":"רב","gloss":"Rabbi","hint":"a title"},` +
  `{"i":2,"lemma":"יהודה","gloss":"Yehudah","hint":"a name"}]}]}`;

/** The user turn for one chunk. Ids are renumbered s0, s1… so the model never
 * sees (or has to copy back) whatever the client uses as an id. */
export function chunkPrompt(chunk: Segment[]): string {
  let out = "";
  chunk.forEach((seg, n) => {
    out += `Segment id: s${n}\n`;
    if (seg.english) out += `Published translation: ${seg.english}\n`;
    out += "Tokens:\n";
    seg.tokens.forEach((t, i) => (out += `  ${i}. ${t}\n`));
    out += "\n";
  });
  return out;
}

export function messages(chunk: Segment[]) {
  return [
    { role: "system", content: SYSTEM_PROMPT },
    { role: "user", content: EXAMPLE_REQUEST },
    { role: "assistant", content: EXAMPLE_RESPONSE },
    { role: "user", content: chunkPrompt(chunk) },
  ];
}

// ── Reading the answer ──────────────────────────────────────────────────────

/**
 * The text (or object) of a model's answer, whatever shape the host gave it.
 *
 * Workers AI answers `{response: "…"}` for most text models, `{response:
 * {…}}` (already parsed) in JSON mode, and OpenAI-style `choices` for the
 * models it serves through that interface. All three have been seen in the
 * documentation; none can be assumed.
 */
export function answerOf(result: unknown): unknown {
  if (typeof result === "string") return result;
  if (!result || typeof result !== "object") return null;
  const r = result as Record<string, unknown>;
  if (r.response !== undefined && r.response !== null) return r.response;
  const choices = r.choices;
  if (Array.isArray(choices) && choices.length > 0) {
    const message = (choices[0] as { message?: { content?: unknown } }).message;
    if (message && message.content !== undefined) return message.content;
  }
  if (Array.isArray(r.segments)) return r;
  return null;
}

/**
 * Finds `{"segments": […]}` in an answer.
 *
 * Tolerant on purpose: a small model asked for JSON still wraps it in a code
 * fence now and then, or introduces it with a sentence, so the object is
 * located in the text rather than assumed to be all of it.
 */
export function parseAnswer(answer: unknown): unknown[] | null {
  let value: unknown = answer;
  if (typeof answer === "string") {
    const start = answer.indexOf("{");
    const end = answer.lastIndexOf("}");
    if (start === -1 || end <= start) return null;
    try {
      value = JSON.parse(answer.slice(start, end + 1));
    } catch {
      return null;
    }
  }
  if (!value || typeof value !== "object") return null;
  const segments = (value as { segments?: unknown }).segments;
  return Array.isArray(segments) ? segments : null;
}

const NOT_LETTERS = /[^א-ת]/g;
const FINALS: Record<string, string> = { ך: "כ", ם: "מ", ן: "נ", ף: "פ", ץ: "צ" };
const HEBREW = /[֐-׿יִ-ﭏ]/g;

/** A lemma as letters only, finals folded: the same key the client counts by. */
export function lemmaKey(value: string): string {
  return value
    .normalize("NFD")
    .replace(NOT_LETTERS, "")
    .replace(/[ךםןףץ]/g, (f) => FINALS[f] ?? f)
    .slice(0, MAX_LEMMA_CHARS);
}

/** At most this many words in a gloss or a hint. The prompt asks for 1-4 and
 * 1-2; the slack is for "a verb of speech". */
export const MAX_FIELD_WORDS = 6;

const fold = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();

/**
 * English for a gloss or hint: no Hebrew at all (so a model echoing the
 * token cannot put the publisher's text into the cache), one line, short,
 * and not the phrase's whole published translation pasted into one field —
 * a gloss is a word's worth of it, not a copy of it.
 */
function english(value: unknown, max: number, translation: string): string {
  if (typeof value !== "string") return "";
  let out = value.replace(HEBREW, "").replace(/\s+/g, " ").trim();
  out = out.split(" ").slice(0, MAX_FIELD_WORDS).join(" ").slice(0, max).trim();
  const whole = fold(translation);
  if (whole.split(" ").length > 3 && fold(out).includes(whole)) return "";
  return out;
}

/**
 * The only path from a model's answer to a {@link Word}.
 *
 * Index in range and an integer, first answer for an index wins, and only
 * the four fields — whatever else the model put in an entry (an echoed
 * token, a Hebrew "text" field) is not copied. This is what lets the shared
 * cache promise it holds no source text.
 */
export function sanitiseWords(raw: unknown, tokenCount: number, translation = ""): Word[] {
  if (!Array.isArray(raw)) return [];
  const seen = new Set<number>();
  const out: Word[] = [];
  for (const entry of raw) {
    if (!entry || typeof entry !== "object") continue;
    const e = entry as Record<string, unknown>;
    const i = typeof e.i === "string" && /^\d+$/.test(e.i) ? Number(e.i) : e.i;
    if (typeof i !== "number" || !Number.isInteger(i) || i < 0 || i >= tokenCount || seen.has(i)) continue;
    seen.add(i);
    out.push({
      i,
      lemma: typeof e.lemma === "string" ? lemmaKey(e.lemma) : "",
      gloss: english(e.gloss, MAX_GLOSS_CHARS, translation),
      hint: english(e.hint, MAX_HINT_CHARS, translation),
    });
  }
  return out.sort((a, b) => a.i - b.i);
}

/**
 * Lines a chunk's answer up with what was asked: one entry per segment, in
 * order, null for a segment the model skipped or answered with nothing.
 */
export function alignChunk(chunk: Segment[], answered: unknown[]): (Word[] | null)[] {
  const byId = new Map<string, unknown>();
  answered.forEach((a, n) => {
    if (!a || typeof a !== "object") return;
    const id = (a as { id?: unknown }).id;
    // By the renumbered id; failing that by position, which is what a model
    // that drops the ids but keeps the order still gets right.
    const key = typeof id === "string" && /^s\d+$/.test(id) ? id : `s${n}`;
    if (!byId.has(key)) byId.set(key, (a as { words?: unknown }).words);
  });
  return chunk.map((seg, n) => {
    const words = sanitiseWords(byId.get(`s${n}`), seg.tokens.length, seg.english);
    return words.length > 0 ? words : null;
  });
}

// ── Calling the model ───────────────────────────────────────────────────────

/** The model, behind an interface so tests pass a fake. In production it is
 * `env.AI.run`. */
export type ModelRunner = (model: string, inputs: Record<string, unknown>) => Promise<unknown>;

export interface ModelConfig {
  model: string;
  /**
   * Extra inputs merged into every call, from LEARN_MODEL_OPTIONS: e.g.
   * `{"response_format":{"type":"json_object"}}` for a model that supports
   * JSON mode, or a reasoning switch for a hybrid model. Empty by default,
   * because a host may reject a field it does not know rather than ignore it.
   */
  options: Record<string, unknown>;
}

/** Runs [task] over [items] with at most [limit] in flight, keeping order. */
export async function mapLimited<T, R>(items: T[], limit: number, task: (item: T, i: number) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length);
  let next = 0;
  const worker = async () => {
    while (next < items.length) {
      const i = next++;
      out[i] = await task(items[i], i);
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
  return out;
}

/** Analyses a chunk; null entries for what the model failed. */
export async function analyseChunk(run: ModelRunner, config: ModelConfig, chunk: Segment[]): Promise<(Word[] | null)[]> {
  try {
    const result = await run(config.model, {
      messages: messages(chunk),
      // Glossing is recall, not invention.
      temperature: 0.1,
      max_tokens: MAX_OUTPUT_TOKENS,
      ...config.options,
    });
    const answered = parseAnswer(answerOf(result));
    if (!answered) return chunk.map(() => null);
    return alignChunk(chunk, answered);
  } catch (err) {
    console.log(`learn: model call failed: ${(err as Error).message}`);
    return chunk.map(() => null);
  }
}

/** Splits a request into model calls: ≤ CHUNK_SEGMENTS phrases and ≤
 * CHUNK_TOKENS tokens each (a single longer phrase goes alone). */
export function chunkSegments(segments: Segment[]): Segment[][] {
  const chunks: Segment[][] = [];
  let current: Segment[] = [];
  let tokens = 0;
  for (const seg of segments) {
    if (current.length > 0 && (current.length >= CHUNK_SEGMENTS || tokens + seg.tokens.length > CHUNK_TOKENS)) {
      chunks.push(current);
      current = [];
      tokens = 0;
    }
    current.push(seg);
    tokens += seg.tokens.length;
  }
  if (current.length > 0) chunks.push(current);
  return chunks;
}

/** Analyses every segment, a chunk at a time, a few chunks at once. */
export async function analyseAll(run: ModelRunner, config: ModelConfig, segments: Segment[]): Promise<(Word[] | null)[]> {
  const chunks = chunkSegments(segments);
  const parts = await mapLimited(chunks, CHUNK_CONCURRENCY, (chunk) => analyseChunk(run, config, chunk));
  return parts.flat();
}
