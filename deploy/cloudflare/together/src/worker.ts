// The learn-together Worker: one Durable Object per room code, and the entry
// point the Pages project reaches through a service binding.
//
// Pages Functions cannot define a Durable Object class, so the rooms live in
// this separate Worker (`openscroll-together`). The Pages project forwards
// /together/* here over a service binding, which is not billed as a second
// request; native apps may call this Worker's own address directly.
//
// Only wiring: the rules are in together.ts, tested without the runtime.

import { DurableObject } from "cloudflare:workers";
import { handleTogether, mintIceServers, RoomCore, type RoomState } from "./together.ts";

export interface Env {
  ROOMS: DurableObjectNamespace<Room>;
  CREATE_LIMIT: RateLimit;
  JOIN_LIMIT: RateLimit;
  ALLOWED_ORIGINS: string;
  /** Secrets (wrangler secret put): a Cloudflare Realtime TURN key. Optional. */
  TURN_KEY_ID?: string;
  TURN_KEY_API_TOKEN?: string;
}

export class Room extends DurableObject<Env> {
  private core: RoomCore;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    const storage = ctx.storage;
    this.core = new RoomCore({
      load: () => storage.get<RoomState>("room"),
      save: (s) => storage.put("room", s),
      clear: async () => {
        await storage.deleteAlarm();
        await storage.deleteAll();
      },
      expireAt: (at) => storage.setAlarm(at),
    });
  }

  create(host: string) {
    return this.core.create(host);
  }
  host(token: string, offer: string | undefined, hold: number) {
    return this.core.host(token, offer, hold);
  }
  join(guest: string, hold: number) {
    return this.core.join(guest, hold);
  }
  answer(guest: string, sdp: string) {
    return this.core.answer(guest, sdp);
  }
  close(token: string) {
    return this.core.close(token);
  }
  async alarm() {
    await this.core.expire();
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/healthz") return new Response("ok");
    if (!url.pathname.startsWith("/together/")) return new Response("not found", { status: 404 });
    return handleTogether(request, {
      room: (code) => env.ROOMS.getByName(code),
      limit: async (kind, key) => (await (kind === "create" ? env.CREATE_LIMIT : env.JOIN_LIMIT).limit({ key })).success,
      iceServers: () => mintIceServers(env.TURN_KEY_ID, env.TURN_KEY_API_TOKEN),
      allowedOrigins: env.ALLOWED_ORIGINS ?? "",
    });
  },
} satisfies ExportedHandler<Env>;
