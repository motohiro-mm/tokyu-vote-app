import assert from "node:assert/strict";
import { timingSafeEqual } from "node:crypto";
import test from "node:test";
import worker from "../archive-site/_worker.js";

crypto.subtle.timingSafeEqual ??= timingSafeEqual;

const host = "https://example.org";
const credentials = "fixture-user:fixture-secret";
const authorized = { Authorization: `Basic ${btoa(credentials)}` };
const image = "/archives/tqrk17/assets/tokyu-rb-logo.png";

test("requires authentication before serving files or redirecting", async () => {
  const env = {
    ARCHIVE_BASIC_AUTH: credentials,
    ASSETS: { fetch: () => assert.fail("An unauthorized request reached the assets") },
  };

  for (const path of ["/", image, "/events/tqrk17/results"]) {
    const response = await worker.fetch(new Request(host + path), env);
    assert.equal(response.status, 401);
    assert.equal(response.headers.get("WWW-Authenticate"), 'Basic realm="Tokyu.rb"');
    assert.equal(response.headers.get("Cache-Control"), "private, no-store");
  }

  const wrongHeaders = { Authorization: `Basic ${btoa("fixture-user:fixture-secrex")}` };
  const request = new Request(host + image, { headers: wrongHeaders });
  assert.equal((await worker.fetch(request, env)).status, 401);
  assert.equal((await worker.fetch(request, { ASSETS: env.ASSETS })).status, 503);
});

test("serves authenticated requests and preserves old URLs", async () => {
  const env = {
    ARCHIVE_BASIC_AUTH: credentials,
    ASSETS: { fetch: () => new Response("asset", { headers: { "Cache-Control": "public" } }) },
  };

  const response = await worker.fetch(new Request(host + image, { headers: authorized }), env);
  assert.equal(response.status, 200);
  assert.equal(await response.text(), "asset");
  assert.equal(response.headers.get("Cache-Control"), "private, no-store");

  const request = new Request(host + "/events/tqrk17/results?category=food", { headers: authorized });
  const redirect = await worker.fetch(request, env);
  assert.equal(redirect.status, 302);
  assert.equal(redirect.headers.get("Location"), host + "/archives/tqrk17/results?category=food");
});
