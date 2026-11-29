# Website security review - 29 October 2026

Scope: CM-2026 static-site builder, generated website, hosted MCAT runtime, pinned source exports, GitHub build workflow and collinbgeorge.com Cloudflare TLS settings. This is a scoped code/configuration review, not an independent penetration test or a guarantee that all vulnerabilities are absent.

## Remediation

- Replaced regex-only removal of active source HTML with a parser-based tag/attribute allowlist and decoded-URL protocol validation. Script, form, embedded document, SVG/MathML and event-handler source markup cannot run in reading pages.
- Added scoped Content-Security-Policy, anti-framing, MIME-sniffing protection, referrer and browser capability restrictions. Retained source downloads are sandboxed when opened in the browser.
- Corrected the hosted MCAT service-worker cache cleanup prefix so it cleans its own old caches and does not target the original app's cache namespace.
- Cloudflare: Always Use HTTPS enabled; minimum TLS 1.2; TLS 1.3 enabled; Full (Strict) certificate validation. Managed edge certificates show Active.
- Enabled HSTS for 12 months with includeSubDomains and preload off, preserving unverified unrelated subdomains.
- Added repeatable security validation to the GitHub build.

## Verification

Local build: 208 reading documents, eight projects, 38 diagram definitions, 251 retained source files. Link/anchor validation: 219 pages, zero missing files, zero missing anchors, zero duplicate IDs. Security regression run: 288 checks, zero errors. The checks include eight hostile-HTML examples, pinned-source SHA-256 comparison, first-party JavaScript syntax checks and required-header presence. They are counts of scoped assertions, not vulnerability coverage.

Live Cloudflare deployment a5816817: SecurityHeaders.com reports A+ for the custom-domain homepage and workers.dev homepage with the intended CSP and HSTS. That rating covers headers only. Direct shell HTTP/TLS probing is blocked by Windows socket policy (WinError 10013), including after network permission; no claim of exhaustive cipher/protocol negotiation testing is made.

## Residual limitations

- MCAT uses inline event handlers and dynamic HTML assembled from its curated question bank. Its path-scoped CSP requires unsafe-inline; unsafe-eval is not allowed. Removing this exception requires an event-binding refactor and behavioral regression validation.
- Styles allow unsafe-inline for Mermaid and app presentation. Main portfolio scripts are restricted to self.
- Browser certificate pinning (HPKP) is deprecated and is not implemented. Normal CA certificate validation, managed renewal, HTTPS redirection and HSTS are used. Pinning Cloudflare's rotating edge certificate would be unsuitable.
- Dependency versions are pinned and archive-integrity checked (Mermaid 12.2.0; Marked 17.0.5). Publisher advisory pages were consulted; this was not a complete transitive software-composition analysis.
- No backend, accounts or server-side patient data handling are implemented by this static site. MCAT progress is browser-local and is not suitable for sensitive health records.
- DNSSEC was off at the registrar during migration; DNSSEC enablement/DS publication remains a separate incomplete setup step.
- Repository privacy and retirement of temporary GitHub Pages fallback remain migration tasks; this report does not assert they are complete.

References:
https://developers.cloudflare.com/workers/static-assets/headers/
https://secure-headers-project.owasp.org/response-headers/
https://github.com/mermaid-js/mermaid/security/advisories
https://github.com/markedjs/marked/security/advisories

## Re-check — 29 November 2026

Scope: the live site at collinbgeorge.com across six Cloudflare deployments on 29 November 2026 (final version `b7f9c193`, built by GitHub Actions from `374bbda`), with a focus on the Smart NOA simulator's inputs. Like the October review, this is a scoped review, not an independent penetration test. The simulator's own record is [Smart NOA Simulator audit — 29 November 2026](https://github.com/collingeorge/Smart-NOA-Controller/blob/main/simulator/AUDIT-2026-11-29.md) (also published at /simulator/audit).

### Checks

| Check | Result |
|---|---|
| Response headers on the simulator | `Content-Security-Policy` (`default-src 'self'; script-src 'self'; frame-ancestors 'none'; object-src 'none'; form-action 'none'`), `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `Permissions-Policy`, `Cross-Origin-Opener-Policy: same-origin`, HSTS 1 year: all present |
| CSP enforcement observed in a browser | Inline scripts are refused (including Cloudflare's injected bot-check script, which is harmless to the site); `blob:` fetches are refused by `connect-src 'self'` |
| Test hooks | The simulator's `window.__smartNoa` test interface is absent in production (enabled only on localhost with `?test=1`) |
| Hostile input (simulator case-file import) | 1,650 oversized-dose and unit-trick files, 200-repeat files for every drug, prototype-pollution keys, forged approvals, implausible patients, degenerate timing: all refused or blocked. One gap found and fixed: no limit on repeated full doses for 11 drugs |
| Published-file integrity | Every published file compared byte for byte with its deploy folder after each deployment: 787 of 787 checkable files match on the final release; 9 are blocked by the site firewall by design |
| Build pipeline | Pinned-source integrity re-generated for CM-2026 `2eaab5a` and Smart-NOA-Controller `51ce719`; the GitHub build verified every pinned file, checked links and ran the security validation before producing the deployed site |

### Incidents

- **Empty file after upload.** One deployment served a 57 KB PDF as 0 bytes. Cause: the file's full path in the deploy folder was 263 characters, over the Windows 260-character limit, and the browser upload sent it empty. Clearing the cache did not help because the stored asset itself was empty. Fixed by redeploying from a short folder name; the maintenance process now says to use one.
- **Hand-made page outside the build.** The simulator's audit page had been added to deploy folders by hand and was not produced by the build. It now lives in the Smart-NOA-Controller repository, so every build includes it.

### Residual limitations (in addition to those above)

- Not an independent penetration test; no authenticated or infrastructure testing. A user can alter their own copy of any static page with browser developer tools.
- Automated browser tests use Chromium only.
- The 21 clinical-source pages behind publisher bot challenges could not be re-opened automatically.
