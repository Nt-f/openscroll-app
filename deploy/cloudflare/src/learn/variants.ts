// Ways of asking for the same analysis with fewer tokens, for the benchmark
// (scripts/bench-learn-variants.ts). NOT used by the Worker: analyse.ts is
// what it sends. A variant goes into analyse.ts only once the benchmark says
// it answers as well, and then with PROMPT_VERSION bumped.
//
// Each variant builds on analyse.ts's prompt and ends in its sanitiseWords,
// so what is compared is only the change named, never a drift.
//
//   baseline   what the Worker sends today
//   bare       the tokens without points or cantillation (Hebrew points are
//              tokens of their own to most tokenisers; the letters carry the
//              word). Indices are kept: a token is stripped, never dropped.
//   bare+ref   bare, and a lemma that is the token's own letters, or them
//              less a prefix, is written as a reference: "=" for the token
//              itself, "=N" for it without its first N letters. Hebrew costs
//              several output tokens a word; "=" costs one.
//   rows       the pointed tokens and lemmas written out, as today, but each
//              segment answered as rows in token order, [lemma, gloss, hint]:
//              the keys and "i" left out, and nothing else changed.
//   bare+rows  bare+ref, and each segment answered as rows in token order,
//              [lemma, gloss, hint], with no keys and no "i". The fewest
//              tokens, and the most to lose: the client places by index.

import {
  EXAMPLE_REQUEST,
  EXAMPLE_RESPONSE,
  SYSTEM_PROMPT,
  alignChunk,
  chunkPrompt,
  parseAnswer,
  sanitiseWords,
  type Segment,
  type Word,
} from "./analyse.ts";

type Message = { role: string; content: string };

export interface Variant {
  name: string;
  messages(chunk: Segment[]): Message[];
  /** The answer, as the client would merge it: per segment, or null. */
  parse(chunk: Segment[], answer: unknown): (Word[] | null)[];
}

// ── Points ──────────────────────────────────────────────────────────────────

/** Points and cantillation, which go; the maqaf (U+05BE), sof pasuq (U+05C3)
 * and geresh/gershayim (U+05F3-4) stay, as punctuation the client keeps. */
const POINTS = /[֑-ׇֽֿׁׂׅׄ]/g;

/** A token's letters without its points. Presentation forms (U+FB1D-FB4F)
 * decompose to a letter and its point, so they come out as plain letters. */
export function bare(token: string): string {
  const out = token.normalize("NFD").replace(POINTS, "").normalize("NFC");
  return out.length > 0 ? out : token;
}

const bareChunk = (chunk: Segment[]): Segment[] => chunk.map((s) => ({ ...s, tokens: s.tokens.map(bare) }));

/** The worked example with its tokens bare. */
const bareExample = EXAMPLE_REQUEST.replace(/^( {2}\d+\. )(.+)$/gm, (_, n: string, t: string) => n + bare(t));

// ── Lemma references ────────────────────────────────────────────────────────

const LETTERS = /[^א-ת]/g;

/** "=" or "=N" back to letters, from the token it was written against. */
export function expandLemma(lemma: unknown, token: string): unknown {
  if (typeof lemma !== "string") return lemma;
  const m = /^=(\d)?$/.exec(lemma.trim());
  if (!m) return lemma;
  const letters = token.replace(LETTERS, "");
  return letters.slice(Number(m[1] ?? 0));
}

const REF_RULE = `- Write "lemma" as "=" when it is the token's own letters, and as "=N" when it is the token's letters without the first N (an inseparable prefix taken off). Write the lemma out in Hebrew letters only when it is neither.`;

const refPrompt = SYSTEM_PROMPT.replace("Reply with JSON only", `${REF_RULE}\nReply with JSON only`);

/** The worked answer with its lemmas as references where they can be. */
const refExample =
  `{"segments":[` +
  `{"id":"x1","words":[` +
  `{"i":0,"lemma":"=1","gloss":"and he said","hint":"a verb of speech"},` +
  `{"i":1,"lemma":"=","gloss":"Hashem","hint":"the Name"},` +
  `{"i":2,"lemma":"=","gloss":"to","hint":"direction"},` +
  `{"i":3,"lemma":"=","gloss":"Moshe","hint":"a name"}]},` +
  `{"id":"x2","words":[` +
  `{"i":0,"lemma":"=","gloss":"said","hint":"a verb of speech"},` +
  `{"i":1,"lemma":"רב","gloss":"Rabbi","hint":"a title"},` +
  `{"i":2,"lemma":"=","gloss":"Yehudah","hint":"a name"}]}]}`;

/** The answer's segments with every reference expanded, before sanitising. */
function expandSegments(chunk: Segment[], answered: unknown[]): unknown[] {
  return answered.map((a, n) => {
    if (!a || typeof a !== "object") return a;
    const id = (a as { id?: unknown }).id;
    const seg = chunk[typeof id === "string" && /^s\d+$/.test(id) ? Number(id.slice(1)) : n];
    const words = (a as { words?: unknown }).words;
    if (!seg || !Array.isArray(words)) return a;
    return {
      ...a,
      words: words.map((w) => {
        if (!w || typeof w !== "object") return w;
        const i = (w as { i?: unknown }).i;
        const token = typeof i === "number" ? seg.tokens[i] : undefined;
        return token === undefined ? w : { ...w, lemma: expandLemma((w as { lemma?: unknown }).lemma, token) };
      }),
    };
  });
}

// ── Rows ────────────────────────────────────────────────────────────────────

const ROWS_PROMPT = `You are a Biblical and Rabbinic Hebrew/Aramaic reading tutor.
You are given phrases already split into numbered tokens, plus a published English translation of each phrase.
Answer each segment with one row per token, in token order: [lemma, gloss, hint].
- lemma: the dictionary form (verbs as the 3ms perfect form, nouns singular absolute), without inseparable prefixes (ו ב כ ל מ ה ש). Write "=" when it is the token's own letters, "=N" when it is the token's letters without the first N; otherwise the lemma in Hebrew letters.
- gloss: a short English gloss for that token in this context, 1-4 words, drawn from the published translation wherever it fits.
- hint: 1-2 words that point at the meaning without giving it.
Rules:
- Exactly as many rows as the segment has tokens, in the same order. Never merge, split, reorder or skip tokens or segments.
- For a token that is only punctuation or a bare particle with no English of its own, use an empty gloss.
Reply with JSON only, no prose and no code fences: {"s0":[[…],…],"s1":[…]}.`;

const rowsExample =
  `{"x1":[["=1","and he said","a verb of speech"],["=","Hashem","the Name"],["=","to","direction"],["=","Moshe","a name"]],` +
  `"x2":[["=","said","a verb of speech"],["רב","Rabbi","a title"],["=","Yehudah","a name"]]}`;

function parseRows(chunk: Segment[], answer: unknown): (Word[] | null)[] {
  let value: unknown = answer;
  if (typeof answer === "string") {
    const start = answer.indexOf("{");
    const end = answer.lastIndexOf("}");
    if (start === -1 || end <= start) return chunk.map(() => null);
    try {
      value = JSON.parse(answer.slice(start, end + 1));
    } catch {
      return chunk.map(() => null);
    }
  }
  if (!value || typeof value !== "object") return chunk.map(() => null);
  const byId = value as Record<string, unknown>;
  return chunk.map((seg, n) => {
    const rows = byId[`s${n}`];
    if (!Array.isArray(rows)) return null;
    // A row count that is not the token count cannot be placed: by order,
    // one row missing would shift every gloss after it onto the wrong word.
    if (rows.length !== seg.tokens.length) return null;
    const raw = rows.map((r, i) =>
      Array.isArray(r) ? { i, lemma: expandLemma(r[0], seg.tokens[i]), gloss: r[1], hint: r[2] } : null,
    );
    const words = sanitiseWords(raw, seg.tokens.length, seg.english);
    return words.length > 0 ? words : null;
  });
}

/** Rows with the lemma written out, never as a reference. */
const ROWS_PLAIN_PROMPT = ROWS_PROMPT.replace(
  ` Write "=" when it is the token's own letters, "=N" when it is the token's letters without the first N; otherwise the lemma in Hebrew letters.`,
  ` In unpointed Hebrew letters.`,
);
const rowsPlainExample =
  `{"x1":[["אמר","and he said","a verb of speech"],["ה","Hashem","the Name"],["אל","to","direction"],["משה","Moshe","a name"]],` +
  `"x2":[["אמר","said","a verb of speech"],["רב","Rabbi","a title"],["יהודה","Yehudah","a name"]]}`;

// ── The variants ────────────────────────────────────────────────────────────

const answerSegments = (answer: unknown) => parseAnswer(answer);

export const VARIANTS: Variant[] = [
  {
    name: "baseline",
    messages: (chunk) => [
      { role: "system", content: SYSTEM_PROMPT },
      { role: "user", content: EXAMPLE_REQUEST },
      { role: "assistant", content: EXAMPLE_RESPONSE },
      { role: "user", content: chunkPrompt(chunk) },
    ],
    parse: (chunk, answer) => {
      const a = answerSegments(answer);
      return a ? alignChunk(chunk, a) : chunk.map(() => null);
    },
  },
  {
    name: "bare",
    messages: (chunk) => [
      { role: "system", content: SYSTEM_PROMPT },
      { role: "user", content: bareExample },
      { role: "assistant", content: EXAMPLE_RESPONSE },
      { role: "user", content: chunkPrompt(bareChunk(chunk)) },
    ],
    parse: (chunk, answer) => {
      const a = answerSegments(answer);
      return a ? alignChunk(chunk, a) : chunk.map(() => null);
    },
  },
  {
    name: "bare+ref",
    messages: (chunk) => [
      { role: "system", content: refPrompt },
      { role: "user", content: bareExample },
      { role: "assistant", content: refExample },
      { role: "user", content: chunkPrompt(bareChunk(chunk)) },
    ],
    parse: (chunk, answer) => {
      const a = answerSegments(answer);
      return a ? alignChunk(chunk, expandSegments(bareChunk(chunk), a)) : chunk.map(() => null);
    },
  },
  {
    name: "rows",
    messages: (chunk) => [
      { role: "system", content: ROWS_PLAIN_PROMPT },
      { role: "user", content: EXAMPLE_REQUEST },
      { role: "assistant", content: rowsPlainExample },
      { role: "user", content: chunkPrompt(chunk) },
    ],
    parse: (chunk, answer) => parseRows(chunk, answer),
  },
  {
    name: "bare+rows",
    messages: (chunk) => [
      { role: "system", content: ROWS_PROMPT },
      { role: "user", content: bareExample },
      { role: "assistant", content: rowsExample },
      { role: "user", content: chunkPrompt(bareChunk(chunk)) },
    ],
    parse: (chunk, answer) => parseRows(bareChunk(chunk), answer),
  },
];
