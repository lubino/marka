# Next step: privacy-first usage telemetry

> Task brief for a coding agent. Read `AGENTS.md` first and follow all of its rules (English on disk, no new dependencies without a written reason, Command Line Tools only, no XCTest, website updated in the same piece of work).

## Goal

Learn **how Marka is used** (which features, how often, on which macOS versions) so the next releases are driven by real usage instead of guesses, **without** being invasive and **without** frequent network traffic. Ship it in the first **Developer ID signed and notarized** release, not before.

Two deliverables:

1. **Client** - a tiny, opt-in telemetry module inside Marka.
2. **Server** - a small self-hosted collector + dashboard web app on the maintainer's Swiss server (Docker, behind the existing Cloudflare tunnel `swiss`), reachable at `https://telemetry.marka.md`.

## Principles (non-negotiable)

- **Three explicit choices.** On first launch of the new version, one unobtrusive sheet asks once:
  - **Share Usage** (full level) - weekly anonymous usage summary as described below.
  - **Share Minimum** (conservative level) - only environment + activity basics: app version, macOS version, arch, days active, crash count. No feature counts, no document shape, no settings.
  - **Don't Share** (decline) - no usage data, ever.
  The sheet states plainly: *"Whatever you choose, Marka sends your choice once, anonymously, so we know how many people decline. No documents, file names or text ever leave your Mac."* The choice can be changed later in Settings → Privacy; the sheet is never shown again.
- **Decline is reported exactly once.** Choosing **Don't Share** sends a single `POST /v1/consent` with `{ "schema": 1, "choice": "decline", "app": "1.2.0", "os": "26.1", "lang": "sk" }` - no install ID, nothing else - and then Marka never contacts the telemetry server again (unless the user later opts in). The full and minimum choices also send the same one-time consent record (with their level) in addition to the weekly reports.
- **Approximate location comes from Cloudflare, not from the app.** The app never asks for Location Services and sends no location. The server reads Cloudflare's visitor-location headers (country, and optionally region) on each request and stores only those; the IP address is never stored or logged. See *Server → Location*.
- **No content, ever.** Never send document text, file names, paths, folder names, Git remotes, commit messages, URLs from documents, search terms, user name, host name, or IP-derived data.
- **No identifiers that track a person.** Use a random install ID (UUID v4) generated locally, rotated every 90 days; never tied to hardware, Apple ID or e-mail. User can reset it.
- **Aggregate locally, send rarely.** Counters accumulate on disk; **one HTTPS POST per week at most** (plus nothing else). No pings at launch, no per-event requests, no retries storm: if sending fails, keep the data and try at the next weekly window. Hard cap: payload < 4 KB.
- **Transparent.** Settings → Privacy shows a **"View what will be sent"** button that displays the exact pending JSON, a toggle, "Reset anonymous ID" and "Delete pending data". The website gets a short `/privacy` page describing exactly this.
- **Fail silent and cheap.** Telemetry must never block the main thread, delay launch (< 0.5 s rule), or show errors. Respect Low Data Mode / expensive networks (`NWPathMonitor`, skip if `isExpensive || isConstrained`).
- **Kill switch.** `defaults write sk.lubino.marka TelemetryDisabled -bool YES` disables it permanently, documented in `documents/Help.md`.

## Client (Marka app)

### Placement

- `Sources/MarkaCore/Telemetry.swift` - Foundation only, unit-tested: counter model, weekly rollup, JSON encoding, size cap, scrubbing.
- `Sources/MarkaApp/Telemetry/TelemetryUploader.swift` - `URLSession` ephemeral configuration (no cookies, no cache), runs on a background queue.
- Settings: new **Privacy** section in the existing Settings window, backed by `EditorSettings` (UserDefaults).

### What is counted (counts and buckets only)

| Group | Metrics |
| --- | --- |
| Environment | app version, macOS major.minor, CPU arch (arm64/x86_64), preferred language (2-letter), Liquid Glass on/off |
| Activity | days active this week (0-7), documents opened (bucketed: 0, 1-5, 6-20, 21+), sessions |
| Document shape | page-count buckets (1, 2-5, 6-20, 21+), share of docs containing tables / code / math / Mermaid / images / task lists |
| Features used (counts) | Export PDF, Print, CLI `-pdf`, Run in Terminal (bash/python), Git Publish, update-from-remote, Auto-load reload, Find/Replace, Insert table/code/image, emoji picker, source view `⌘/`, thumbnails, Content list `⌘L`, tutorial opened |
| Settings snapshot | autosave on/off, auto-load on/off, git enabled, font family category (serif/sans/mono), zoom bucket |
| Health | crash count (from existing `CrashReporter`, no stack traces unless the user separately agrees), launch-time bucket |

Anything not in this table is **not** collected. Adding a metric later requires updating this table, the website `/privacy` page and the "View what will be sent" output.

### Payload example

```json
{
  "schema": 1,
  "id": "6d1f…(rotating UUID)",
  "week": "2027-W03",
  "app": "1.2.0",
  "os": "26.1",
  "arch": "arm64",
  "lang": "sk",
  "activeDays": 5,
  "docsOpened": "6-20",
  "features": { "exportPDF": 4, "gitPublish": 2, "runTerminal": 7, "mermaid": 1 },
  "settings": { "autosave": true, "autoload": true, "git": true },
  "health": { "crashes": 0, "launch": "<0.5s" }
}
```

### Send schedule

- Check at most once per app launch and once every 24 h while running whether ≥ 7 days have passed since the last successful send; if yes, send the closed weeks (max 4 weeks queued, older ones dropped).
- Endpoint: `POST https://telemetry.marka.md/v1/report`, `Content-Type: application/json`, timeout 10 s, no redirects followed.

### Tests

- Unit tests in `Tests/MarkaCoreTests/main.swift`: bucketing, rollup across week boundaries, ID rotation, scrubbing (a fake document with paths/text must never appear in output), payload < 4 KB, disabled state sends nothing.
- UI test: first-run sheet appears once, "Not Now" persists, Settings toggle works.

## Server (self-hosted on Swiss)

### Stack

Keep it tiny and boring, ARM64 (Raspberry Pi) friendly:

- **Go** single binary (or Node/Bun if preferred) + **SQLite** file, one Docker container, image < 30 MB.
- Lives next to the existing services under `/home/rpi/docker/marka-telemetry/` with a `docker-compose.yml`; public route `telemetry.marka.md` via the existing Cloudflare tunnel **`swiss`** (add the ingress rule / public hostname; DNS is on Cloudflare).
- Source in a new repo `https://git.lubino.sk/lubino/marka-telemetry` (Forgejo), deploy = pull + `docker compose up -d --build`.

### Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| POST | `/v1/report` | Accept one payload; validate against schema 1, reject > 4 KB or unknown fields; store; respond `204` |
| GET | `/` | Dashboard (protected) |
| GET | `/api/stats` | JSON aggregates for the dashboard (protected) |
| GET | `/public` | Optional public page with a few aggregate numbers ("Marka in numbers") for the website |
| POST | `/v1/consent` | One-time consent record (`full` / `minimum` / `decline`); store choice + location from headers; respond `204` |
| GET | `/v1/consent/current` | Current consent version + texts (ingest token) |
| DELETE | `/v1/data/{installId}` | Withdraw consent and erase that install's data (ingest token) |
| * | `/admin/consent`, `/admin/tokens` | CMP and token management UI (admin token + Cloudflare Access) |
| GET | `/healthz` | Health check |

### Location (via Cloudflare)

Traffic arrives through the Cloudflare tunnel `swiss`, so the origin never sees the client IP directly - Cloudflare adds request headers that survive the tunnel:

- `CF-IPCountry` - ISO country code (e.g. `SK`, `ES`). On by default (Cloudflare → Network → IP Geolocation).
- With **Rules → Transform Rules → Managed Transforms → "Add visitor location headers"** enabled on the `marka.md` zone, also `cf-region`, `cf-region-code`, `cf-ipcity`, `cf-ipcontinent`, `cf-iplatitude`, `cf-iplongitude`, `cf-timezone`.

Store **only country + region code** (and continent for charts). Do not store city or coordinates - region is enough to see where people decline and keeps the data non-identifying. `T1` (Tor) and `XX` (unknown) are stored as-is.

### Privacy on the server

- **Do not log or store IP addresses** (disable access logs for `/v1/report`; Cloudflare forwards `CF-Connecting-IP` - ignore it). No user agent stored.
- Rate limit per install ID (max 10 reports/day) and globally; drop malformed data silently.
- Retention: raw reports 13 months, then only weekly aggregates are kept.
- Dashboard behind **Cloudflare Access** (maintainer e-mail only) - no own login code.

### Consent management (CMP)

The server is the single source of truth for consent, with its own admin UI (`/admin/consent`) and API:

- **Consent text versions.** The wording and the field lists of each level (`full`, `minimum`, `decline`) are stored as versioned, immutable records (`consent_version`: id, published_at, text per language, field list per level). Every consent record and every weekly report carries the `consentVersion` the user saw. Publishing a new version that collects more data makes the app re-ask users on older versions (the app fetches `GET /v1/consent/current` only when it is about to send anyway - never on its own schedule; a decliner is never re-asked).
- **Consent log.** Append-only table: timestamp, choice, level, consent version, app version, OS, language, country, region, install ID (null for decline). No edits, only new rows (a change of mind is a new row).
- **Withdrawal and erasure.** The app's Settings → Privacy has **Withdraw and delete my data**: sends one `DELETE /v1/data/{installId}`; the server deletes all reports for that ID and logs an anonymous `withdraw` row. The admin UI can do the same by install ID (e.g. on an e-mail request) and export one ID's data as JSON (right of access).
- **Admin views.** Consent split per version and over time, map per country/region, decline rate per country, withdrawals, current consent versions; CSV export of the consent log.
- **Data processing record.** A static page in the admin UI documenting purpose, fields per level, retention, location (self-hosted on Swiss, Cloudflare as transport only) - the basis for the website `/privacy` page.

### Access token management

All non-public endpoints require a bearer token; tokens are managed in the admin UI (`/admin/tokens`) and via CLI (`marka-telemetry token create|list|revoke`) for bootstrap.

- **Token types and scopes:**
  - `ingest` - embedded in an app release, allows only `POST /v1/report`, `POST /v1/consent`, `DELETE /v1/data/*`, `GET /v1/consent/current`. One token per app version (or minor line), so a leaked/abused token can be revoked without affecting other releases; it is not treated as a secret, it only scopes and rate-limits.
  - `read` - dashboard/API read-only (`/api/stats`, exports), e.g. for scripts or a public stats widget.
  - `admin` - consent versions, erasure, token management.
- **Lifecycle:** create (name, scope, optional expiry, optional allowed app version), list (name, scope, prefix, created, last used, request count), rotate (new secret, old one valid for a grace period), revoke (immediate).
- **Storage:** only a salted hash (argon2id or SHA-256 with server pepper) plus a short visible prefix (`mkt_ing_ab12…`); the full token is shown once at creation.
- **Enforcement:** per-token rate limits and quotas, `401`/`403` without detail, audit log of every admin action (who, what, when).
- **Defense in depth:** `/admin/*` and `/api/*` additionally behind Cloudflare Access; `/v1/*` public but token-gated and rate-limited.

### Dashboard (static HTML + small JS chart lib bundled locally, no CDN)

- Weekly active installs (unique IDs per week), version adoption, macOS versions, arch split.
- Consent split (full / minimum / decline) over time and **on a map by country / region**, including decline rate per country.
- Feature usage ranking (share of active installs using each feature per week).
- Document shape: how many use tables / code / math / Mermaid.
- Retention: installs active in week N that are still active in N+4.
- Crash rate per version.
- CSV export.

## Website and docs (same piece of work)

- `https://marka.md/privacy` - plain-language page: what is sent, how often, how to see it, how to turn it off, retention, server location (self-hosted, no third parties).
- README "Privacy" section and `documents/Help.md` entry.
- Changelog entry for the release.

## Acceptance criteria

- [ ] Fresh install: no network request of any kind until the user answers the consent sheet (verify with Little Snitch / `nettop`).
- [ ] **Don't Share**: exactly one `/v1/consent` request with no install ID, then zero requests forever.
- [ ] **Share Minimum**: weekly payload contains only the minimum field set.
- [ ] Server stores country/region from Cloudflare headers, never IP, city or coordinates.
- [ ] Opted in: at most one request per 7 days, payload < 4 KB, matches "View what will be sent" byte-for-byte.
- [ ] Opted out or kill switch: zero requests.
- [ ] No document content, file name, path or IP stored anywhere (unit tests + server code review).
- [ ] Launch time and memory budgets from `AGENTS.md` still met; bundle still ≤ 10 MB.
- [ ] CMP: versioned consent texts, append-only consent log, withdrawal/erasure from the app and the admin UI, per-ID JSON export.
- [ ] Tokens: ingest/read/admin scopes, hashed at rest, create/rotate/revoke/expiry in the UI and CLI, per-token rate limits, admin audit log.
- [ ] Server runs on Swiss in Docker, reachable at `https://telemetry.marka.md`, dashboard behind Cloudflare Access.
- [ ] Website `/privacy`, README, Help and changelog updated and published.
- [ ] Ships only in the first Developer ID signed + notarized release.

## Out of scope

Third-party analytics SDKs (Google, Firebase, Sentry, TelemetryDeck, etc.), per-event streaming, A/B testing, crash stack upload without separate consent, server-side end-user accounts (admin access is via tokens + Cloudflare Access).
