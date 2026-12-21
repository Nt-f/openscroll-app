// Per-IP rate limits for the Learn endpoints.
//
// Native apps send no Origin, so an origin check cannot tell the app from a
// script; what is left is to make abuse expensive for the abuser and cheap
// for us. Two budgets, because the two paths cost very differently: a cache
// hit is one KV read, a miss is several model calls.
//
// The Workers rate-limiting binding is used when one is bound (LEARN_LIMITER
// with a namespace; see the README). Without it, each isolate keeps its own
// fixed windows in memory. That is weaker — a determined client spread over
// many isolates gets more — but it costs nothing and needs no configuration,
// and the size caps still bound what any single request can spend.

/** The rate-limiting binding's interface, as far as we use it. */
export interface RateLimitBinding {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

export interface Limiter {
  /** True when [key] may go ahead. */
  allow(key: string): Promise<boolean>;
}

/** Fixed windows per key, held in this isolate. */
export class MemoryLimiter implements Limiter {
  private readonly max: number;
  private readonly windowMs: number;
  private readonly now: () => number;
  constructor(max: number, windowMs: number, now: () => number = Date.now) {
    this.max = max;
    this.windowMs = windowMs;
    this.now = now;
  }

  private readonly windows = new Map<string, { start: number; count: number }>();

  async allow(key: string): Promise<boolean> {
    const t = this.now();
    let w = this.windows.get(key);
    if (!w || t - w.start >= this.windowMs) {
      w = { start: t, count: 0 };
      this.windows.set(key, w);
      // An isolate lives a while; do not let it collect every IP it has seen.
      if (this.windows.size > 10_000) {
        for (const [k, v] of this.windows) if (t - v.start >= this.windowMs) this.windows.delete(k);
      }
    }
    w.count++;
    return w.count <= this.max;
  }
}

class BindingLimiter implements Limiter {
  private readonly binding: RateLimitBinding;
  private readonly prefix: string;
  constructor(binding: RateLimitBinding, prefix: string) {
    this.binding = binding;
    this.prefix = prefix;
  }
  async allow(key: string): Promise<boolean> {
    try {
      return (await this.binding.limit({ key: `${this.prefix}:${key}` })).success;
    } catch {
      // A limiter that cannot answer must not take the feature down with it.
      return true;
    }
  }
}

/** The budgets. Per minute, per IP. */
export const LIMITS = {
  /** Requests that reach the model: the first reader of a volume, opening
   * a few sections a minute (a long section is two or three requests). */
  analyse: 30,
  /** Every Learn request, hits included: a reader scrolling fast through a volume. */
  any: 240,
  /** Account checks (each one fetches the store's account page). */
  account: 10,
} as const;

const memory = {
  analyse: new MemoryLimiter(LIMITS.analyse, 60_000),
  any: new MemoryLimiter(LIMITS.any, 60_000),
  account: new MemoryLimiter(LIMITS.account, 60_000),
};

/**
 * The limiter for one budget. A bound limiter has one rate for all keys, so
 * the strict budget (the model) uses the binding and the loose ones stay in
 * memory, where their only job is to stop a flood.
 */
export function limiterFor(kind: keyof typeof LIMITS, binding?: RateLimitBinding): Limiter {
  if (kind === "analyse" && binding) return new BindingLimiter(binding, kind);
  return memory[kind];
}

/** The caller's address, as Cloudflare saw it. */
export function clientIp(request: Request): string {
  return request.headers.get("CF-Connecting-IP") ?? request.headers.get("X-Forwarded-For")?.split(",")[0]?.trim() ?? "unknown";
}
