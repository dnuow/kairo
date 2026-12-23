// Cached release-metadata edge worker for updates.wound.jp.net.
// Shields KAIRO update checks from GitHub's 60 req/hr unauthenticated API limit
// while keeping release assets hosted and verified directly on GitHub Releases.
const UPSTREAM = "https://api.github.com/repos/dnuow/kairo/releases/latest";

export default {
  async fetch(request, env, ctx) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method Not Allowed", { status: 405 });
    }
    const url = new URL(request.url);
    if (url.pathname !== "/" && url.pathname !== "/latest.json") {
      return new Response("Not Found", { status: 404 });
    }
    const cache = caches.default;
    const cacheKey = new Request("https://updates.wound.jp.net/latest.json", { method: "GET" });
    let response = await cache.match(cacheKey);
    if (!response) {
      const headers = {
        "User-Agent": "KAIRO-Updates-Edge/1.0",
        "Accept": "application/vnd.github+json",
      };
      if (env && env.GITHUB_TOKEN) headers["Authorization"] = `Bearer ${env.GITHUB_TOKEN}`;
      const upstream = await fetch(UPSTREAM, { headers });
      if (!upstream.ok) {
        return new Response("Upstream unavailable", { status: 502 });
      }
      const body = await upstream.text();
      response = new Response(body, {
        status: 200,
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "public, max-age=300, s-maxage=300",
        },
      });
      ctx.waitUntil(cache.put(cacheKey, response.clone()));
    }
    return request.method === "HEAD"
      ? new Response(null, { status: response.status, headers: response.headers })
      : response;
  },
};
