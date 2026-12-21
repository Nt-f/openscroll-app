// Who is syncing: an anonymous id for the ArtScroll account linked to the
// calling device, proved rather than claimed.
//
// The client cannot simply send its user id: ArtScroll's ids are small
// sequential integers, so anyone could read or overwrite anyone's progress
// by counting. Instead the client sends its session token (the same
// `x-artscroll-device` the store pages take, and which the web build already
// sends through this Worker), and the Worker asks ArtScroll whose device that
// is: the store's account page for a linked device reads "User ID: N".
//
// Stored nowhere: the user id, the token, the device id. What is kept is
//   - the anonymous id, HMAC-SHA256(LEARN_ID_SECRET, "artscroll:" + user id),
//     which keys the progress rows;
//   - for a few hours, digest(token) → anonymous id in KV, so a sync does not
//     fetch the store page every time.
// Without the secret nobody — including whoever reads the database — can go
// from a row back to an account.

import { APP_HOST } from "../proxy.ts";
import type { KvLike } from "./segments.ts";

/** How long a verified token is trusted before the store is asked again. */
export const ACCOUNT_TTL_SECONDS = 6 * 60 * 60;

export type Fetcher = typeof fetch;

async function hmacHex(secret: string, message: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(message));
  return [...new Uint8Array(mac)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** The anonymous id for an ArtScroll user id. */
export function anonymousId(secret: string, userId: string): Promise<string> {
  return hmacHex(secret, `artscroll:${userId}`);
}

/** The user id on the store's account page, or null when the device is not linked. */
export function userIdFrom(html: string): string | null {
  // The page is served whether or not the device is linked; only a linked
  // one carries the line.
  const m = /User\s+ID:\s*(\d{1,12})\b/i.exec(html.replace(/<[^>]+>/g, " "));
  return m ? m[1] : null;
}

/** A session token as the API hands them out: no spaces, nothing exotic. */
export function plausibleToken(token: string | null): token is string {
  return !!token && token.length >= 8 && token.length <= 256 && /^[A-Za-z0-9._~+/=-]+$/.test(token);
}

/**
 * The anonymous id for the account linked to [token]; null when it has none
 * (or ArtScroll could not say); undefined when [budget] refuses the check.
 * Fails closed: no id, no sync — the reader's progress stays on the device,
 * which is where it lives anyway.
 */
export async function resolveAccount(
  token: string,
  secret: string,
  cache: KvLike | null,
  fetcher: Fetcher = fetch,
  budget: () => Promise<boolean> = async () => true,
  fresh = false,
): Promise<string | null | undefined> {
  const cacheKey = `acct:${await hmacHex(secret, `token:${token}`)}`;
  // Fresh: the device has not synced as anyone yet (just linked, or
  // relinked to another account with the same session), so a cached answer
  // could name the account it was linked to before.
  if (cache && !fresh) {
    const known = await cache.get(cacheKey).catch(() => null);
    if (known) return known;
  }
  // Undefined: over budget, as distinct from null, "not linked".
  if (!(await budget())) return undefined;
  let html: string;
  try {
    const response = await fetcher(`${APP_HOST}/store-restore.php?action=login_artscroll_dot_com_form`, {
      headers: { "x-artscroll-device": token },
      redirect: "manual",
    });
    if (!response.ok) return null;
    html = await response.text();
  } catch {
    return null;
  }
  const userId = userIdFrom(html);
  if (!userId) return null;
  const anon = await anonymousId(secret, userId);
  if (cache) await cache.put(cacheKey, anon, { expirationTtl: ACCOUNT_TTL_SECONDS }).catch(() => {});
  return anon;
}
