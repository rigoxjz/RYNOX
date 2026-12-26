import assert from "node:assert/strict";
import { test } from "node:test";
import { makeServer } from "./helpers.ts";

test("two people edit the same collaborative playlist", async () => {
  const { call } = makeServer("rooms");
  const made = await call("POST", "/l2g/collab", { body: { name: "Viaje", by: "Ana", tracks: [{ id: "a1", title: "Uno" }] } });
  assert.equal(made.status, 200);
  const url = `/l2g/collab/${made.body.code}`;
  await call("POST", `${url}/tracks`, { body: { by: "Beto", tracks: [{ id: "b2" }, { id: "a1" }] } });
  let seen = (await call("GET", url)).body;
  assert.deepEqual(seen.tracks.map((t: any) => [t.track.id, t.by]), [["a1", "Ana"], ["b2", "Beto"]]);
  seen = (await call("DELETE", `${url}/tracks/a1`)).body;
  assert.equal(seen.tracks.length, 1);
  assert.equal((await call("GET", "/l2g/collab/NOPE")).status, 404);
  assert.equal((await call("POST", `${url}/tracks`, { body: { tracks: [{}] } })).status, 400);
});
