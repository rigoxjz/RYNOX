// Rynox collaborative playlists. One row per song, so two people editing at once never overwrite each other.
import type { Ctx } from "./context.ts";
import { HttpError, json, match, readJson } from "./http.ts";

const Alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const MaxTracks = 500;

function newCode(): string {
  return Array.from(crypto.getRandomValues(new Uint8Array(10)), (b) => Alphabet[b % 32]).join("");
}

const text = (v: unknown, max: number, fallback: string) => (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : fallback);

async function view(ctx: Ctx, code: string): Promise<Response> {
  const list = await ctx.sql.prepare("SELECT name FROM collab WHERE code = ?").bind(code).first<{ name: string }>();
  if (!list) throw new HttpError(404, "no_playlist");
  const { results } = await ctx.sql.prepare("SELECT track, added_by FROM collab_tracks WHERE code = ? ORDER BY added_at, rowid")
    .bind(code).all<{ track: string; added_by: string }>();
  return json({ code, name: list.name, tracks: results.map((r) => ({ track: JSON.parse(r.track), by: r.added_by })) });
}

async function add(ctx: Ctx, code: string, body: Record<string, unknown>): Promise<void> {
  const by = text(body.by, 40, "Alguien");
  const tracks = Array.isArray(body.tracks) ? body.tracks.slice(0, 50) : [];
  const count = await ctx.sql.prepare("SELECT COUNT(*) AS n FROM collab_tracks WHERE code = ?").bind(code).first<{ n: number }>();
  if (Number(count?.n ?? 0) + tracks.length > MaxTracks) throw new HttpError(409, "playlist_full");
  const inserts = tracks.map((t) => {
    const id = (t as { id?: unknown } | null)?.id;
    const raw = JSON.stringify(t);
    if (typeof id !== "string" || !id || id.length > 64 || raw.length > 4000) throw new HttpError(400, "bad_track");
    return ctx.sql.prepare("INSERT OR IGNORE INTO collab_tracks (code, track_id, track, added_by, added_at) VALUES (?, ?, ?, ?, ?)")
      .bind(code, id, raw, by, ctx.now());
  });
  if (inserts.length) await ctx.sql.batch(inserts);
}

export async function collabRoute(ctx: Ctx, request: Request, path: string): Promise<Response | null> {
  const base = `${ctx.cfg.base}/collab`;
  const method = request.method;
  if (method === "POST" && path === base) {
    const body = await readJson(request);
    const code = newCode();
    await ctx.sql.prepare("INSERT INTO collab (code, name, created_at) VALUES (?, ?, ?)")
      .bind(code, text(body.name, 80, "Playlist"), ctx.now()).run();
    await add(ctx, code, body);
    return view(ctx, code);
  }
  let p: Record<string, string> | null;
  if (method === "GET" && (p = match(`${base}/:code`, path))) return view(ctx, p.code);
  if (method === "POST" && (p = match(`${base}/:code/tracks`, path))) {
    const body = await readJson(request);
    const found = await ctx.sql.prepare("SELECT 1 FROM collab WHERE code = ?").bind(p.code).first();
    if (!found) throw new HttpError(404, "no_playlist");
    await add(ctx, p.code, body);
    return view(ctx, p.code);
  }
  if (method === "DELETE" && (p = match(`${base}/:code/tracks/:id`, path))) {
    await ctx.sql.prepare("DELETE FROM collab_tracks WHERE code = ? AND track_id = ?").bind(p.code, p.id).run();
    return view(ctx, p.code);
  }
  return null;
}
