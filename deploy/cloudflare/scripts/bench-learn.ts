// Benchmarks candidate models for Learn mode against the contract the Worker
// actually needs. A port of the SvelteKit tree's scripts/bench-learn.py, with
// one difference that matters: it imports the Worker's own prompt, chunking
// and parser (src/learn/analyse.ts) instead of a hand-kept copy, so it can
// never measure a prompt the Worker does not send.
//
// What decides whether a model can serve this is not how good its Hebrew is.
// It is whether it returns exactly one entry per token, at the right index,
// for every segment — the client merges by index and drops everything else,
// so a model that loses count leaves a page of words with no English, silently.
//
//   cover  tokens with exactly one in-range entry, over tokens sent  (the one that matters)
//   dup    indices answered more than once
//   stray  entries pointing outside the token array (or not entries at all)
//   drop   tokens in segments the model ignored entirely
//   gloss  content tokens (with Hebrew letters) that came back with English
//   s/seg  seconds per segment: what the reader waits
//
// Workers AI, through its OpenAI-compatible endpoint (an API token with
// "Workers AI: Read"):
//
//   CF_ACCOUNT_ID=… CF_API_TOKEN=… node --experimental-strip-types scripts/bench-learn.ts
//
// Any other OpenAI-compatible host (e.g. a local Ollama):
//
//   node --experimental-strip-types scripts/bench-learn.ts --base http://127.0.0.1:11434/v1 --models gemma4:e4b
//
// Flags: --models a,b  --chunks 4,6,8  --repeats 2  --options '{"response_format":{"type":"json_object"}}'
//        --no-example (drop the worked example, to see why it is there)
//
// Note: this calls the REST endpoint; the Worker calls the AI binding. The
// model and the prompt are the same; the response envelope differs, which is
// why answerOf() reads both.

import { CHUNK_SEGMENTS, MAX_OUTPUT_TOKENS, SYSTEM_PROMPT, answerOf, chunkPrompt, messages, parseAnswer, type Segment } from "../src/learn/analyse.ts";

// Twelve phrases, pointed as printed, each with its English: Mishnaic Hebrew,
// Aramaic and Chumash, because Learn mode is offered on every shelf and the
// three do not read alike. Not repeated: a model asked the same phrase six
// times can pattern-match its way to a good score. The same corpus as the
// SvelteKit benchmark, so the numbers compare.
const CORPUS: [string, string][] = [
  ["מֵאֵימָתַי קוֹרִין אֶת שְׁמַע בְּעַרְבִית", "From when may one recite the Shema in the evening"],
  ["מִשָּׁעָה שֶׁהַכֹּהֲנִים נִכְנָסִים לֶאֱכוֹל בִּתְרוּמָתָן", "From the time the Kohanim enter to eat their terumah"],
  ["עַד סוֹף הָאַשְׁמוּרָה הָרִאשׁוֹנָה", "Until the end of the first watch"],
  ["דִּבְרֵי רַבִּי אֱלִיעֶזֶר", "These are the words of Rabbi Eliezer"],
  ["וַחֲכָמִים אוֹמְרִים עַד חֲצוֹת", "But the Sages say until midnight"],
  ["רַבָּן גַּמְלִיאֵל אוֹמֵר עַד שֶׁיַּעֲלֶה עַמּוּד הַשַּׁחַר", "Rabban Gamliel says until the break of dawn"],
  ["מַאי שְׁנָא דְּתָנֵי בְּעַרְבִית בְּרֵישָׁא", "What is different that he taught the evening first"],
  ["לִתְנֵי דְּשַׁחֲרִית בְּרֵישָׁא", "Let him teach the morning first"],
  ["בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם וְאֵת הָאָרֶץ", "In the beginning God created the heavens and the earth"],
  ["וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר וַיְהִי אוֹר", "And God said let there be light and there was light"],
  ["שְׁמַע יִשְׂרָאֵל ה׳ אֱלֹהֵינוּ ה׳ אֶחָד", "Hear O Israel Hashem is our God Hashem is One"],
  ["וְאָהַבְתָּ אֵת ה׳ אֱלֹהֶיךָ בְּכָל לְבָבְךָ", "And you shall love Hashem your God with all your heart"],
];

/** The Workers AI text models worth trying, as of this writing. Edit freely. */
const CANDIDATES = [
  "@cf/google/gemma-4-26b-a4b-it",
  "@cf/qwen/qwen3-30b-a3b-fp8",
  "@cf/qwen/qwen3.8-27b",
  "@cf/meta/llama-3.3-70b-instruct-fp8-fast",
  "@cf/meta/llama-4-scout-17b-16e-instruct",
  "@cf/mistralai/mistral-small-3.1-24b-instruct",
  "@cf/openai/gpt-oss-20b",
];

/** The client's tokeniser (app/lib/core/learn_text.dart): whitespace, then the maqaf. */
function tokenize(hebrew: string): string[] {
  const out: string[] = [];
  for (const run of hebrew.split(/\s+/)) {
    if (!run) continue;
    let start = 0;
    for (let i = 0; i < run.length; i++) {
      if (run[i] === "־") {
        out.push(run.slice(start, i + 1));
        start = i + 1;
      }
    }
    if (start < run.length) out.push(run.slice(start));
  }
  return out;
}

function arg(name: string, fallback = ""): string {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 && i + 1 < process.argv.length ? process.argv[i + 1] : fallback;
}

const account = process.env.CF_ACCOUNT_ID ?? "";
const base = arg("base", account ? `https://api.cloudflare.com/client/v4/accounts/${account}/ai/v1` : "");
const key = arg("key", process.env.CF_API_TOKEN ?? process.env.OPENSCROLL_LLM_KEY ?? "");
const models = arg("models", CANDIDATES.join(",")).split(",").map((m) => m.trim()).filter(Boolean);
const chunks = arg("chunks", String(CHUNK_SEGMENTS)).split(",").map(Number).filter((n) => n > 0);
const repeats = Number(arg("repeats", "1"));
const extra = JSON.parse(arg("options", "{}")) as Record<string, unknown>;
const withExample = !process.argv.includes("--no-example");

if (!base) {
  console.error("Set CF_ACCOUNT_ID and CF_API_TOKEN, or pass --base (and --key).");
  process.exit(2);
}

async function ask(model: string, chunk: Segment[]): Promise<{ took: number; answered: unknown[] }> {
  const body = {
    model,
    messages: withExample ? messages(chunk) : [{ role: "system", content: SYSTEM_PROMPT }, { role: "user", content: chunkPrompt(chunk) }],
    temperature: 0.1,
    max_tokens: 4096,
    ...extra,
  };
  const started = performance.now();
  const response = await fetch(`${base.replace(/\/$/, "")}/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(key ? { Authorization: `Bearer ${key}` } : {}) },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(300_000),
  });
  const took = (performance.now() - started) / 1000;
  if (!response.ok) throw new Error(`${response.status} ${(await response.text()).slice(0, 200)}`);
  // Cloudflare's REST API wraps results in {result: …}; the OpenAI-compatible
  // endpoint does not. Read either.
  const payload = (await response.json()) as Record<string, unknown>;
  const inner = payload.result ?? payload;
  return { took, answered: parseAnswer(answerOf(inner)) ?? [] };
}

/** Grades one answer at the index level, before any sanitising forgives it. */
function score(chunk: Segment[], answered: unknown[]) {
  const r = { sent: 0, covered: 0, dup: 0, stray: 0, drop: 0, glossed: 0, content: 0 };
  const seen = new Map<string, string>();
  const answeredIds = new Set<string>();
  answered.forEach((a, n) => {
    if (!a || typeof a !== "object") return void r.stray++;
    const rawId = (a as { id?: unknown }).id;
    const id = typeof rawId === "string" && /^s\d+$/.test(rawId) ? rawId : `s${n}`;
    const seg = chunk[Number(id.slice(1))];
    const words = (a as { words?: unknown }).words;
    if (!seg || !Array.isArray(words)) return void (r.stray += Array.isArray(words) ? words.length : 1);
    answeredIds.add(id);
    for (const w of words) {
      const i = w && typeof w === "object" ? (w as { i?: unknown }).i : undefined;
      if (typeof i !== "number" || !Number.isInteger(i) || i < 0 || i >= seg.tokens.length) {
        r.stray++;
        continue;
      }
      const k = `${id}:${i}`;
      if (seen.has(k)) {
        r.dup++;
        continue;
      }
      seen.set(k, String((w as { gloss?: unknown }).gloss ?? "").trim());
    }
  });
  chunk.forEach((seg, n) => {
    r.sent += seg.tokens.length;
    if (!answeredIds.has(`s${n}`)) r.drop += seg.tokens.length;
    seg.tokens.forEach((t, i) => {
      if (!/[א-ת]/.test(t)) return;
      r.content++;
      if (seen.get(`s${n}:${i}`)) r.glossed++;
    });
  });
  r.covered = seen.size;
  return r;
}

const segments: Segment[] = CORPUS.map(([hebrew, english], i) => ({ id: `p${i}`, tokens: tokenize(hebrew), english }));
const pct = (a: number, b: number) => (b ? `${((a / b) * 100).toFixed(1)}%` : "-");

console.log(`${"model".padEnd(46)}${"n".padStart(3)}${"cover".padStart(8)}${"dup".padStart(5)}${"stray".padStart(7)}${"drop".padStart(6)}${"gloss".padStart(8)}${"s/seg".padStart(7)}`);
for (const model of models) {
  for (const size of chunks) {
    const t = { sent: 0, covered: 0, dup: 0, stray: 0, drop: 0, glossed: 0, content: 0 };
    const latencies: number[] = [];
    let failed = 0;
    for (let rep = 0; rep < repeats; rep++) {
      for (let s = 0; s < segments.length; s += size) {
        const chunk = segments.slice(s, s + size);
        try {
          const { took, answered } = await ask(model, chunk);
          latencies.push(took / chunk.length);
          const r = score(chunk, answered);
          for (const k of Object.keys(t) as (keyof typeof t)[]) t[k] += r[k];
        } catch (err) {
          failed++;
          console.error(`    ${model}: ${(err as Error).message}`);
        }
      }
    }
    const mean = latencies.length ? latencies.reduce((a, b) => a + b, 0) / latencies.length : NaN;
    console.log(
      `${model.padEnd(46)}${String(size).padStart(3)}${pct(t.covered, t.sent).padStart(8)}${String(t.dup).padStart(5)}${String(t.stray).padStart(7)}` +
        `${String(t.drop).padStart(6)}${pct(t.glossed, t.content).padStart(8)}${mean.toFixed(1).padStart(7)}${failed ? `   (${failed} failed)` : ""}`,
    );
  }
}
