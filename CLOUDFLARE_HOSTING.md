# Portfolio hosting

The public site is https://collinbgeorge.com/, served by the static-assets Worker `collinbgeorge-portfolio` in the existing Sanctir, LLC Cloudflare account. Both apex and www are bound to this Worker. Domain registration remains at Squarespace; authoritative DNS is Cloudflare. Mail and verification records are preserved.

GitHub Pages is retired. The Full HTML portfolio workflow builds, verifies and uploads a `cloudflare-static-site` artifact, then publishes it to the Worker with Wrangler. Deployment is automatic: a push to `main` touching `tools/site/**` or `wrangler.jsonc` publishes the site, but only after the pinned-source integrity check, the link and anchor check and the security validation have all passed, so a failed gate stops the deploy instead of shipping a broken page.

`wrangler.jsonc` declares the built asset directory and nothing else. It deliberately declares no routes, so the custom domains bound to the Worker in the dashboard keep their own lifecycle and are untouched by a deploy.

Credentials live in two GitHub repository secrets, `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`. The token is an account API token scoped to deploying only this Worker, not an account-wide key. The deploy step is conditional on that secret being non-empty, so a repository without it still builds and verifies, and reports the deploy as skipped rather than failing. No credential is stored in this repository.

If the token is revoked or CI is unavailable, the manual route still works: download and extract the `cloudflare-static-site` artifact, then upload its contents using New deployment in the Cloudflare dashboard.

The CM-2026 source snapshot is read from its pinned Git commit via git archive, allowing builds in this private repository. Other project snapshots and dependency integrity checks remain pinned. Public website pages and their intentional source downloads remain public even though this hosting repository is private.
