// Ephemeral JPEG cover-art host for art.wound.jp.net (Discord Rich Presence).
// Validates JPEG magic bytes and size cap, stores in KV with 24h TTL.
const MAX_BYTES = 512 * 1024;
const TTL_SECONDS = 86400;

function isJpeg(buf) {
  return buf.byteLength >= 4 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "POST" && url.pathname === "/upload") {
      if (!env || !env.ART) return new Response("Storage unavailable", { status: 503 });
      const data = new Uint8Array(await request.arrayBuffer());
      if (data.byteLength === 0 || data.byteLength > MAX_BYTES || !isJpeg(data)) {
        return new Response("Invalid JPEG", { status: 400 });
      }
      const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", data));
      const id = [...digest.slice(0, 12)].map((b) => b.toString(16).padStart(2, "0")).join("");
      await env.ART.put(id, data, { expirationTtl: TTL_SECONDS });
      return new Response(JSON.stringify({ url: `https://art.wound.jp.net/${id}.jpg`, ttl: TTL_SECONDS }), {
        status: 200,
        headers: { "Content-Type": "application/json; charset=utf-8" },
      });
    }
    const match = (request.method === "GET" || request.method === "HEAD") && url.pathname.match(/^\/([0-9a-f]{24})\.jpg$/);
    if (match && env && env.ART) {
      const value = await env.ART.get(match[1], "arrayBuffer");
      if (!value) return new Response("Not Found", { status: 404 });
      const headers = {
        "Content-Type": "image/jpeg",
        "Cache-Control": "public, max-age=86400, immutable",
        "Content-Length": String(value.byteLength),
      };
      return request.method === "HEAD" ? new Response(null, { status: 200, headers }) : new Response(value, { status: 200, headers });
    }
    return new Response("Not Found", { status: 404 });
  },
};
