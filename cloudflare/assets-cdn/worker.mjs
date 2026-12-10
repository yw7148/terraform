// The bucket is public for individual object reads only. No credentials are
// needed, and no caller-controlled hostname, query, or headers reach OCI.
const HOST = "assets.youngwon.me";
const ORIGIN = "https://objectstorage.ap-chuncheon-1.oraclecloud.com/n/axvrt4xcuvem/b/youngwon-public-assets/o/";

function error(status, message, extra = {}) {
  return new Response(message, {
    status,
    headers: { "Cache-Control": "no-store", "Content-Type": "text/plain; charset=utf-8", ...extra },
  });
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.hostname !== HOST) return error(404, "Not found");
    if (!["GET", "HEAD"].includes(request.method)) {
      return error(405, "Method not allowed", { Allow: "GET, HEAD" });
    }
    if (url.protocol !== "https:") {
      return Response.redirect("https://" + HOST + url.pathname + url.search, 308);
    }

    // Upload names use nonempty URL-safe segments. No encoded delimiters,
    // empty segments, or dot components are accepted.
    const segments = url.pathname.slice(1).split("/");
    if (!segments.every((part) => /^[A-Za-z0-9._~-]+$/.test(part) && part !== "." && part !== "..")) {
      return error(404, "Not found");
    }

    let origin;
    try {
      origin = await fetch(ORIGIN + segments.join("/"), {
        method: request.method,
        redirect: "manual",
        cf: { cacheEverything: true, cacheTtlByStatus: { "200": 3600, "201-599": -1 } },
      });
    } catch {
      return error(502, "Origin unavailable");
    }

    if (origin.status === 404) return error(404, "Not found");
    if (origin.status !== 200) return error(502, "Origin unavailable");

    const headers = new Headers();
    for (const name of ["content-type", "cache-control", "content-length", "etag", "last-modified", "cf-cache-status", "age"]) {
      const value = origin.headers.get(name);
      if (value !== null) headers.set(name, value);
    }
    headers.set("X-Content-Type-Options", "nosniff");
    // All objects are public; allow anonymous cross-origin fonts and fetches.
    headers.set("Access-Control-Allow-Origin", "*");
    return new Response(request.method === "HEAD" ? null : origin.body, { status: 200, headers });
  },
};
