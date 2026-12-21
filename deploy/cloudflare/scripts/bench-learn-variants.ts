// Benchmarks the token-saving variants in src/learn/variants.ts against the
// prompt the Worker sends, on the segments readers would really send.
//
//   cd app && dart run tool/learn_segments_dump.dart /some/where/segments.json <corpus xml>…
//   CF_ACCOUNT_ID=… CF_API_TOKEN=… node --experimental-strip-types scripts/bench-learn-variants.ts \
//     --segments /some/where/segments.json --repeats 3
//
// (The segments file holds the publisher's text: keep it outside the repo.)
//
// Per variant, over every pass:
//   in/out     prompt and completion tokens per pass (what is paid for)
//   neurons    Workers AI's own unit, when it reports one
//   s/call     seconds per model call (what the reader waits)
//   cover      tokens the client could place an entry on, over tokens sent
//   gloss      content tokens (with Hebrew letters) that came back with English
//   lemma=     same lemma as the baseline's first pass, where both have one
//   gloss=     same gloss as the baseline's first pass (case and punctuation folded)
//   gloss~     mean word overlap with it (Jaccard), for a gloss said otherwise
// The baseline's own later passes against its first are the noise floor:
// a variant is as good as the baseline when it agrees with it as well as the
// baseline agrees with itself.
//
// Flags: --variants a,b  --repeats 3  --limit N (segments)  --lanes 4
//        --model …  --options '{…}' (default: the Worker's, thinking off)

import { readFileSync } from "node:fs";
import { MAX_OUTPUT_TOKENS, answerOf, chunkSegments, type Segment, type Word } from "../src/learn/analyse.ts";
import { DEFAULT_MODEL } from "../src/learn/segments.ts";
import { VARIANTS } from "../src/learn/variants.ts";

function arg(name: string, fallback = ""): string {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 && i + 1 < process.argv.length ? process.argv[i + 1] : fallback;
}

const account = process.env.CF_ACCOUNT_ID ?? "";
const base = arg("base", account ? `https://api.cloudflare.com/client/v4/accounts/${account}/ai/v1` : "");
const key = arg("key", process.env.CF_API_TOKEN ?? "");
const model = arg("model", DEFAULT_MODEL);
// What the Worker sends for its default model (segments.ts modelConfig).
const options = JSON.parse(arg("options", model === DEFAULT_MODEL ? '{"chat_template_kwargs":{"enable_thinking":false}}' : "{}"));
const repeats = Number(arg("repeats", "3"));
const lanes = Number(arg("lanes", "4"));
const wanted = arg("variants", VARIANTS.map((v) => v.name).join(",")).split(",");
const variants = VARIANTS.filter((v) => wanted.includes(v.name));
if (!base || !arg("segments")) {
  console.error("Set CF_ACCOUNT_ID and CF_API_TOKEN (or --base), and --segments <file>.");
  process.exit(2);
}
let segments = JSON.parse(readFileSync(arg("segments"), "utf8")) as Segment[];
if (arg("limit")) segments = segments.slice(0, Number(arg("limit")));
const chunks = chunkSegments(segments);

type Call = { took: number; input: number; output: number; neurons: number; words: (Word[] | null)[] };

async function call(variant: (typeof VARIANTS)[number], chunk: Segment[]): Promise<Call> {
  const started = performance.now();
  for (let attempt = 0; ; attempt++) {
    try {
      const response = await fetch(`${base.replace(/\/$/, "")}/chat/completions`, {
        method: "POST",
        headers: { "Content-Type": "application/json", ...(key ? { Authorization: `Bearer ${key}` } : {}) },
        body: JSON.stringify({ model, messages: variant.messages(chunk), temperature: 0.1, max_tokens: MAX_OUTPUT_TOKENS, ...options }),
        signal: AbortSignal.timeout(180_000),
      });
      if (!response.ok) throw new Error(`${response.status} ${(await response.text()).slice(0, 160)}`);
      const payload = (await response.json()) as Record<string, unknown>;
      const inner = (payload.result ?? payload) as Record<string, unknown>;
      const usage = (inner.usage ?? {}) as Record<string, number>;
      return {
        took: (performance.now() - started) / 1000,
        input: usage.prompt_tokens ?? 0,
        output: usage.completion_tokens ?? 0,
        neurons: usage.neurons ?? 0,
        words: variant.parse(chunk, answerOf(inner)),
      };
    } catch (err) {
      if (attempt >= 2) {
        console.error(`    ${variant.name}: ${(err as Error).message}`);
        return { took: (performance.now() - started) / 1000, input: 0, output: 0, neurons: 0, words: chunk.map(() => null) };
      }
      await new Promise((r) => setTimeout(r, 3000 * (attempt + 1)));
    }
  }
}

/** Every chunk once, [lanes] at a time: per segment id, its words. */
async function pass(variant: (typeof VARIANTS)[number]) {
  const out = new Map<string, Word[] | null>();
  const calls: Call[] = [];
  let next = 0;
  await Promise.all(
    Array.from({ length: lanes }, async () => {
      while (next < chunks.length) {
        const chunk = chunks[next++];
        const c = await call(variant, chunk);
        calls.push(c);
        chunk.forEach((s, n) => out.set(s.id, c.words[n]));
      }
    }),
  );
  return { out, calls };
}

const fold = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
function jaccard(a: string, b: string): number {
  const x = new Set(fold(a).split(" ").filter(Boolean));
  const y = new Set(fold(b).split(" ").filter(Boolean));
  if (x.size === 0 && y.size === 0) return 1;
  let both = 0;
  for (const w of x) if (y.has(w)) both++;
  return both / (x.size + y.size - both);
}

function grade(result: Map<string, Word[] | null>, reference: Map<string, Word[] | null> | null) {
  const g = { sent: 0, placed: 0, content: 0, glossed: 0, lemmaBoth: 0, lemmaSame: 0, glossBoth: 0, glossSame: 0, overlap: 0 };
  for (const seg of segments) {
    const words = new Map((result.get(seg.id) ?? []).map((w) => [w.i, w]));
    const ref = new Map((reference?.get(seg.id) ?? []).map((w) => [w.i, w]));
    seg.tokens.forEach((t, i) => {
      g.sent++;
      const w = words.get(i);
      if (w) g.placed++;
      if (!/[א-ת]/.test(t)) return;
      g.content++;
      if (w?.gloss) g.glossed++;
      const r = ref.get(i);
      if (!w || !r || !reference) return;
      if (w.lemma && r.lemma) {
        g.lemmaBoth++;
        if (w.lemma === r.lemma) g.lemmaSame++;
      }
      if (w.gloss && r.gloss) {
        g.glossBoth++;
        if (fold(w.gloss) === fold(r.gloss)) g.glossSame++;
        g.overlap += jaccard(w.gloss, r.gloss);
      }
    });
  }
  return g;
}

const pct = (a: number, b: number) => (b ? `${((a / b) * 100).toFixed(1)}%` : "-");
const tokens = segments.reduce((n, s) => n + s.tokens.length, 0);
console.log(`${model} · ${segments.length} segments, ${tokens} tokens, ${chunks.length} calls a pass · ${repeats} passes`);
console.log(
  `${"variant".padEnd(11)}${"in".padStart(8)}${"out".padStart(8)}${"neurons".padStart(9)}${"s/call".padStart(8)}${"cover".padStart(8)}${"gloss".padStart(8)}${"lemma=".padStart(8)}${"gloss=".padStart(8)}${"gloss~".padStart(8)}`,
);

let reference: Map<string, Word[] | null> | null = null;
for (const variant of variants) {
  const passes: Awaited<ReturnType<typeof pass>>[] = [];
  for (let r = 0; r < repeats; r++) passes.push(await pass(variant));
  // The baseline's first pass is what everything is compared with; its own
  // later passes give the noise floor.
  const isBaseline = variant.name === "baseline";
  if (isBaseline) reference = passes[0].out;
  const graded = passes.map((p, r) => grade(p.out, isBaseline && r === 0 ? null : reference));
  const calls = passes.flatMap((p) => p.calls);
  const sum = (f: (g: ReturnType<typeof grade>) => number) => graded.reduce((n, g) => n + f(g), 0);
  const agreeing = isBaseline ? graded.slice(1) : graded;
  const asum = (f: (g: ReturnType<typeof grade>) => number) => agreeing.reduce((n, g) => n + f(g), 0);
  console.log(
    `${variant.name.padEnd(11)}` +
      `${Math.round(calls.reduce((n, c) => n + c.input, 0) / repeats).toString().padStart(8)}` +
      `${Math.round(calls.reduce((n, c) => n + c.output, 0) / repeats).toString().padStart(8)}` +
      `${(calls.reduce((n, c) => n + c.neurons, 0) / repeats).toFixed(0).padStart(9)}` +
      `${(calls.reduce((n, c) => n + c.took, 0) / calls.length).toFixed(1).padStart(8)}` +
      `${pct(sum((g) => g.placed), sum((g) => g.sent)).padStart(8)}` +
      `${pct(sum((g) => g.glossed), sum((g) => g.content)).padStart(8)}` +
      `${pct(asum((g) => g.lemmaSame), asum((g) => g.lemmaBoth)).padStart(8)}` +
      `${pct(asum((g) => g.glossSame), asum((g) => g.glossBoth)).padStart(8)}` +
      `${(asum((g) => g.glossBoth) ? asum((g) => g.overlap) / asum((g) => g.glossBoth) : NaN).toFixed(2).padStart(8)}`,
  );
}
