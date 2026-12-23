# Setting up `wound.jp.net` for KAIRO

KAIRO supports three optional Cloudflare Workers on `wound.jp.net`. None of them are required for offline or Iroh P2P playback, and all client features fall back gracefully if a subdomain is not yet deployed.

## 1. Point `wound.jp.net` to Cloudflare

1. Add `wound.jp.net` to your Cloudflare account (Free plan is sufficient for all three workers).
2. Update your domain registrar's nameservers to the two nameservers Cloudflare gives you, and wait for the zone status to show **Active**.
3. You do **not** need to create manual A/CNAME DNS records for the worker subdomains — `custom_domain = true` in each `wrangler*.toml` automatically provisions DNS + TLS certificates on deploy.

## 2. Deploy the Workers

### Option A: One-click deploy via GitHub Actions (no Node.js / Wrangler needed locally)
1. In Cloudflare Dashboard → **My Profile → API Tokens → Create Token** using the **Edit Cloudflare Workers** template (include `Account: Workers Scripts: Edit`, `Account: Workers KV Storage: Edit`, and `Zone: Workers Routes: Edit` for `wound.jp.net`).
2. In your GitHub repo **Settings → Secrets and variables → Actions**, add a repository secret named **`CLOUDFLARE_API_TOKEN`**.
3. Open **Actions → Deploy wound.jp.net Cloudflare Workers → Run workflow** (choose `release/0.8.5` or `main`).

### Option B: Local Wrangler CLI

Install Node.js 20+ if needed, authenticate Wrangler once (`npx wrangler login`), then run from `tools/jams-worker/`:

### A. `relay.wound.jp.net` — Hosted Jams / Watch Together Relay
```bash
npx wrangler deploy -c wrangler.toml
```
Verifies live at `https://relay.wound.jp.net`. Use with `KAIRO_JAMS_RELAY=https://relay.wound.jp.net` (or enter it when hosting over HTTPS relay).

### B. `updates.wound.jp.net` — Cached Update-Check Mirror
```bash
npx wrangler deploy -c wrangler.updates.toml
```
*(Optional: set a read-only GitHub token with `npx wrangler secret put GITHUB_TOKEN -c wrangler.updates.toml` to raise upstream GitHub rate limits from 60 to 5,000 req/hr.)*

KAIRO automatically falls back to `https://updates.wound.jp.net/latest.json` whenever `api.github.com` fails or rate-limits an update check. All release downloads and SHA-256 checks still verify against GitHub Releases.

### C. `art.wound.jp.net` — Ephemeral Discord Cover-Art Host
```bash
npx wrangler kv namespace create ART -c wrangler.art.toml
```
Copy the returned `id` into `tools/jams-worker/wrangler.art.toml` (uncommenting the `[[kv_namespaces]]` block), then deploy:
```bash
npx wrangler deploy -c wrangler.art.toml
```
Accepts `POST https://art.wound.jp.net/upload` (JPEG <= 512 KiB, 24h auto-TTL) and serves `GET https://art.wound.jp.net/<hash>.jpg`.
