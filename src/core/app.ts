// every http route the server answers, the same on node and cloudflare; room sockets are opened by the adapters

import { signInApp, signOut, webCallback, webLogin } from "./auth.ts";
import { applyChanges, changesSince } from "./changes.ts";
import { ProtocolVersion, ServerVersion } from "./config.ts";
import type { Ctx } from "./context.ts";
import { errorResponse, HttpError, json, match, readJson } from "./http.ts";
import { isOfficialRequest } from "./official.ts";
import {
  createInvite, createPlaylist, deletePlaylist, editPlaylist, joinWithInvite, leavePlaylist, myPlaylists, playlistView, removeMember,
} from "./playlists.ts";
import { createRoom, roomInfo } from "./rooms.ts";
import { loadSession, requireSession } from "./sessions.ts";
import { deleteMe, editMe, follow, followList, profileView, removeShare, searchUsers, setListeningTime, setShares, upsertShare, userByHandle } from "./users.ts";
import { collabRoute } from "./collab.ts";
import { playlistPage, userPage } from "./web/pages.ts";

export async function handle(request: Request, ctx: Ctx): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname.length > 1 ? url.pathname.replace(/\/+$/, "") : url.pathname;
  try {
    // a browser change signed in by cookie has to come from our own pages, never from some other site
    if (request.method !== "GET" && request.method !== "HEAD" && !request.headers.get("Authorization")) {
      const origin = request.headers.get("Origin");
      if (origin && origin !== new URL(ctx.cfg.publicUrl).origin) throw new HttpError(403, "bad_origin");
    }
    return (await route(request, url, path, ctx)) ?? json({ error: "not_found" }, 404);
  } catch (e) {
    if (e instanceof HttpError) return errorResponse(e);
    console.log(`${request.method} ${path} failed: ${(e as Error)?.stack ?? e}`);
    return json({ error: "server" }, 500);
  }
}

async function route(request: Request, url: URL, path: string, ctx: Ctx): Promise<Response | null> {
  const method = request.method;
  const base = ctx.cfg.base;
  const at = (pattern: string) => match(pattern, path);
  let p: Record<string, string> | null;

  if (method === "GET" && path === `${base}/health`) return health(ctx, request, path);

  // official servers reject forks and unsigned clients on every app api route, leaving only public web pages and verified browser sessions
  if (ctx.cfg.mode === "official" && ctx.cfg.appKey && path.startsWith(`${base}/`)) {
    await enforceOfficialApp(request, path, ctx);
  }

  if (method === "POST" && path === `${base}/rooms`) return createRoom(ctx, request);
  if (method === "GET" && (p = at(`${base}/rooms/:code`))) return roomInfo(ctx, request, p.code);

  if (path === `${base}/collab` || path.startsWith(`${base}/collab/`)) return collabRoute(ctx, request, path);

  // everything below needs discord, so other people's servers stop here
  if (ctx.cfg.mode !== "official") return path.startsWith(`${base}/`) ? json({ error: "not_here" }, 404) : null;

  if (method === "GET" && (p = at("/playlist/:id"))) return playlistPage(ctx, request, p.id, url.searchParams.get("invite"));
  if (method === "GET" && (p = at("/user/:handle"))) return userPage(ctx, request, p.handle);

  if (method === "POST" && path === `${base}/auth/discord`) return signInApp(ctx, request);
  if (method === "GET" && path === `${base}/auth/web/login`) return webLogin(ctx, url);
  if (method === "GET" && path === `${base}/auth/web/callback`) return webCallback(ctx, url);
  if (method === "POST" && path === `${base}/auth/logout`) return signOut(ctx, request);

  if (path === `${base}/me`) {
    const session = await requireSession(ctx, request);
    if (method === "GET") return json(await profileView(ctx, session.userId, session.userId));
    if (method === "PATCH") {
      await editMe(ctx, session, await readJson(request));
      return json(await profileView(ctx, session.userId, session.userId));
    }
    if (method === "DELETE") {
      await deleteMe(ctx, session);
      return json({ ok: true });
    }
  }
  if (method === "PUT" && path === `${base}/me/time`) {
    await setListeningTime(ctx, await requireSession(ctx, request), await readJson(request));
    return json({ ok: true });
  }
  if (method === "PUT" && path === `${base}/me/shares`) {
    const session = await requireSession(ctx, request);
    await setShares(ctx, session, await readJson(request));
    return json(await profileView(ctx, session.userId, session.userId));
  }
  if (method === "POST" && path === `${base}/me/shares/item`) {
    const session = await requireSession(ctx, request);
    await upsertShare(ctx, session, await readJson(request));
    return json({ ok: true });
  }
  if (method === "DELETE" && path === `${base}/me/shares/item`) {
    const session = await requireSession(ctx, request);
    await removeShare(ctx, session, url.searchParams.get("kind") ?? "", url.searchParams.get("ref") ?? "");
    return json({ ok: true });
  }
  if (method === "GET" && path === `${base}/me/playlists`) return json({ playlists: await myPlaylists(ctx, await requireSession(ctx, request)) });

  if (method === "GET" && path === `${base}/users`) {
    const session = await requireSession(ctx, request);
    return json({ people: await searchUsers(ctx, session.userId, url.searchParams.get("q") ?? "") });
  }
  if (method === "GET" && (p = at(`${base}/users/:handle/followers`) ?? at(`${base}/users/:handle/following`) ?? at(`${base}/users/:handle/mutuals`))) {
    const viewer = await loadSession(ctx, request);
    const before = Number.parseInt(url.searchParams.get("before") ?? "", 10);
    const which = path.endsWith("/followers") ? "followers" : path.endsWith("/mutuals") ? "mutuals" : "following";
    return json(await followList(ctx, viewer?.userId ?? null, p.handle, which, Number.isFinite(before) ? before : null));
  }
  if (method === "GET" && (p = at(`${base}/users/:handle`))) {
    const viewer = await loadSession(ctx, request);
    const user = await userByHandle(ctx, p.handle);
    return json(await profileView(ctx, user.id, viewer?.userId ?? null));
  }
  if ((method === "POST" || method === "DELETE") && (p = at(`${base}/users/:handle/follow`))) {
    await follow(ctx, await requireSession(ctx, request), p.handle, method === "POST");
    return json({ ok: true });
  }

  if (method === "POST" && path === `${base}/playlists`) {
    return json(await createPlaylist(ctx, await requireSession(ctx, request), await readJson(request)), 201);
  }
  if ((p = at(`${base}/playlists/:id`))) {
    if (method === "GET") return json(await playlistView(ctx, p.id, (await loadSession(ctx, request))?.userId ?? null));
    if (method === "PATCH") return json(await editPlaylist(ctx, await requireSession(ctx, request), p.id, await readJson(request)));
    if (method === "DELETE") {
      await deletePlaylist(ctx, await requireSession(ctx, request), p.id);
      return json({ ok: true });
    }
  }
  if ((p = at(`${base}/playlists/:id/changes`))) {
    if (method === "POST") return json(await applyChanges(ctx, await requireSession(ctx, request), p.id, await readJson(request)));
    if (method === "GET") {
      const since = Number.parseInt(url.searchParams.get("since") ?? "0", 10) || 0;
      const reply = await changesSince(ctx, (await loadSession(ctx, request))?.userId ?? null, p.id, since);
      const etag = `W/"p-${p.id}-${reply.version}"`;
      const unchanged = !("reset" in reply && reply.reset) && Array.isArray(reply.changes) && reply.changes.length === 0;
      if (unchanged && request.headers.get("If-None-Match") === etag) {
        return new Response(null, { status: 304, headers: { ETag: etag, "Cache-Control": "no-store" } });
      }
      return json(reply, 200, { ETag: etag });
    }
  }
  if (method === "POST" && (p = at(`${base}/playlists/:id/invites`))) return json(await createInvite(ctx, await requireSession(ctx, request), p.id), 201);
  if (method === "POST" && (p = at(`${base}/playlists/:id/join`))) {
    const body = await readJson(request);
    return json(await joinWithInvite(ctx, await requireSession(ctx, request), p.id, body.invite));
  }
  if (method === "POST" && (p = at(`${base}/playlists/:id/leave`))) {
    await leavePlaylist(ctx, await requireSession(ctx, request), p.id);
    return json({ ok: true });
  }
  if (method === "DELETE" && (p = at(`${base}/playlists/:id/members/:userId`))) {
    await removeMember(ctx, await requireSession(ctx, request), p.id, p.userId);
    return json({ ok: true });
  }
  return null;
}

// enforces native official-app signatures on the official API while keeping browser pages on the official site working
async function enforceOfficialApp(request: Request, path: string, ctx: Ctx): Promise<void> {
  const base = ctx.cfg.base;
  if (path === `${base}/auth/web/login` || path === `${base}/auth/web/callback`) return;
  if (await isOfficialRequest(ctx.cfg.appKey, request, path, ctx.now())) return;
  // any request carrying a bearer token is from an app client and must carry a valid official signature
  if (request.headers.get("Authorization")) throw new HttpError(403, "unofficial_build");
  const method = request.method;
  const isPeopleList = method === "GET" && Boolean(
    match(`${base}/users/:handle/followers`, path)
      ?? match(`${base}/users/:handle/following`, path)
      ?? match(`${base}/users/:handle/mutuals`, path),
  );
  if (isPeopleList) {
    const fetchSite = request.headers.get("Sec-Fetch-Site");
    const referer = request.headers.get("Referer") ?? "";
    if (fetchSite === "same-origin" || referer.startsWith(`${ctx.cfg.publicUrl}/`)) return;
  }
  const isWebSessionRoute =
    ((method === "GET" || method === "DELETE") && path === `${base}/me`)
    || (method === "POST" && path === `${base}/auth/logout`)
    || ((method === "POST" || method === "DELETE") && Boolean(match(`${base}/users/:handle/follow`, path)));
  if (isWebSessionRoute) {
    const session = await loadSession(ctx, request);
    if (session?.kind === "web") return;
  }
  throw new HttpError(403, "unofficial_build");
}

// what the app's server pill asks: green when verified and reachable, warning sign when a fork is blocked
async function health(ctx: Ctx, request: Request, path: string): Promise<Response> {
  const officialOnly = ctx.cfg.mode === "official" && !!ctx.cfg.appKey;
  const appVerified = officialOnly ? await isOfficialRequest(ctx.cfg.appKey, request, path, ctx.now()) : true;
  return json({
    name: ctx.cfg.name,
    version: ServerVersion,
    protocol: ProtocolVersion,
    mode: ctx.cfg.mode,
    discord: ctx.cfg.mode === "official",
    needsPassword: ctx.cfg.mode !== "official" && !!ctx.cfg.joinPassword,
    maxRoomSize: ctx.cfg.maxRoomSize,
    officialOnly,
    appVerified,
  }, 200, { "Access-Control-Allow-Origin": "*" });
}
