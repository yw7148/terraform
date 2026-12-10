import assert from "node:assert/strict";
import { test } from "node:test";
import worker from "./worker.mjs";

const host = "https://assets.youngwon.me";
const origin = "https://objectstorage.ap-chuncheon-1.oraclecloud.com/n/axvrt4xcuvem/b/youngwon-public-assets/o/";

test("GET maps its safe object key to the fixed bucket, dropping query and request headers", async (t) => {
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, origin + "blog/v1/logo.svg");
    assert.deepEqual(options, {
      method: "GET", redirect: "manual",
      cf: { cacheEverything: true, cacheTtlByStatus: { "200": 3600, "201-599": -1 } },
    });
    return new Response("<svg/>", {
      headers: {
        "Content-Type": "image/svg+xml",
        "Cache-Control": "public, max-age=31536000, immutable",
        "CF-Cache-Status": "HIT",
        "Set-Cookie": "private=1",
      },
    });
  });
  const response = await worker.fetch(new Request(host + "/blog/v1/logo.svg?ignored=yes", {
    headers: { Authorization: "Bearer test", Cookie: "secret=test" },
  }));
  assert.equal(response.status, 200);
  assert.equal(await response.text(), "<svg/>");
  assert.equal(response.headers.get("Content-Type"), "image/svg+xml");
  assert.equal(response.headers.get("Cache-Control"), "public, max-age=31536000, immutable");
  assert.equal(response.headers.get("CF-Cache-Status"), "HIT");
  assert.equal(response.headers.get("Set-Cookie"), null);
  assert.equal(response.headers.get("Access-Control-Allow-Origin"), "*");
});

test("HEAD returns metadata without a body", async (t) => {
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, origin + "health/x.txt");
    assert.equal(options.method, "HEAD");
    return new Response("fixture", { headers: { "Content-Length": "7", "Content-Type": "text/plain" } });
  });
  const response = await worker.fetch(new Request(host + "/health/x.txt", { method: "HEAD" }));
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("Content-Length"), "7");
  assert.equal(await response.text(), "");
});

test("no listing, invalid object keys, foreign hosts or public mutation reach OCI", async (t) => {
  const fetch = t.mock.method(globalThis, "fetch", () => { throw new Error("origin must not run"); });
  for (const url of [host + "/", host + "/a//b", host + "/a/", host + "/a%2Fb", "https://other.example/a"]) {
    assert.equal((await worker.fetch(new Request(url))).status, 404);
  }
  for (const method of ["POST", "PUT", "DELETE", "OPTIONS"]) {
    const response = await worker.fetch(new Request(host + "/a", { method }));
    assert.equal(response.status, 405);
    assert.equal(response.headers.get("Allow"), "GET, HEAD");
  }
  assert.equal(fetch.mock.callCount(), 0);
});

test("missing objects remain 404 and redirects or upstream errors are not followed/cached at the edge", async (t) => {
  for (const code of [404, 302, 403, 500]) {
    const fetch = t.mock.method(globalThis, "fetch", async () => new Response("origin details", { status: code }));
    const response = await worker.fetch(new Request(host + "/missing"));
    assert.equal(response.status, code === 404 ? 404 : 502);
    assert.equal(response.headers.get("Cache-Control"), "no-store");
    assert.notEqual(await response.text(), "origin details");
    fetch.mock.restore();
  }
});
