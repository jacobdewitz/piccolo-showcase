# Security and operations

[Back to overview](../README.md)

Piccolo is on the public internet, holds customer, payroll, and financial data, and is operated by a team without a
dedicated ops person. So the defaults have to be safe, and the app has to tell us when something's wrong.

- [Defense in depth at the edge](#defense-in-depth-at-the-edge)
- [Headers and Content Security Policy](#headers-and-content-security-policy)
- [Authorization](#authorization)
- [Secrets](#secrets)
- [Background jobs and scheduling](#background-jobs-and-scheduling)
- [Backups](#backups)
- [Observability](#observability)
- [Code](#code)

## Defense in depth at the edge

```mermaid
flowchart LR
    req["Request"] --> bot["BotProtection middleware: first in the stack"]
    bot -->|"probe path, hidden file, scanner UA, non-GET /"| blocked["403, connection closed"]
    bot --> attack["Rack::Attack throttles"]
    attack -->|"over limit"| tooMany["429 with Retry-After"]
    attack --> rails["Rails: CSRF, auth, strong params"]
```

**[BotProtection](code/bot_protection.rb)** is custom Rack middleware, inserted with `config.middleware.unshift` so it
runs before everything else. It rejects the traffic that filled our logs: `.env` and `.git` probes, WordPress and PHP
paths, config and secret files at predictable paths, directory traversal, known scanner user agents (sqlmap, nikto,
nuclei, and others), and `POST /`. Blocked requests never reach the router, so they cost almost nothing and don't
create `RoutingError` noise. It deliberately does **not** block generic clients like curl or Python, and it skips
`/assets` and `/cable`. It's covered by its own tests.

```ruby
# Any path segment starting with "." (/.git, /.claude/settings.json, /assets/.env, ...).
# Checked even under /assets. /.well-known/ is a real standard (security.txt lives there).
HIDDEN_FILE_PATTERN = %r{/\.(?!well-known/)}
```

**[Rack::Attack](code/rack_attack.rb)** throttles per IP, backed by its own Redis database:

| Throttle | Limit |
|---|---|
| Logins | 5 `POST`s per 5 minutes |
| Password reset emails | 2 per 20 minutes |
| API (Elm front ends poll it) | 2,000 per 15 minutes |
| Everything else | 1,500 per 5 minutes, generous enough for 20+ staff behind one shared IP |

Localhost and private networks are safelisted, and throttled clients get a `429` with a `Retry-After` header.

## Headers and Content Security Policy

- **secure_headers** sets `X-Frame-Options: DENY`, `nosniff`, HSTS for one year including subdomains, and a strict
  referrer policy. Its CSP is deliberately turned off, so there's exactly one CSP: the one Rails sets.
- **A nonce-based CSP.** `script-src 'self'` plus a nonce, `object-src 'none'`, and `frame-ancestors 'none'`. Inline
  scripts (chart setup, Elm bootstrapping) must carry the nonce.
- **Turbo-compatible nonces.** Turbo keeps the CSP of the first page it loads, so a per-request nonce would break
  inline scripts after the first navigation. The nonce is derived from the session, so it stays the same across a
  session's visits and differs between sessions. Integration tests check both properties.

```ruby
# Turbo keeps the CSP of the first page it loads, so the nonce has to stay the same across a session's page
# visits. Visitors without a session yet (first hit on the login page) get a random one.
config.content_security_policy_nonce_generator = lambda { |request|
  request.session.id.to_s.presence || SecureRandom.base64(16)
}
```

## Authorization

- Roles (admin, supervisor, PCQI, sales team) are enforced on the server for every role-changing path. The profile
  form can never change roles, the API never grants admin (even to admins), and supervisors can change only time
  defaults on other users. A dedicated [security test file](../testing/code/security_test.rb) covers privilege
  escalation, admin-only pages, expired admin sessions, attachment access, open redirects, session fixation, and CSRF.
- Strong params are permission-aware. For example, `supervisor_approved` is dropped from an update unless the user
  can approve hours.
- Redirects after create only go to local paths.
- PgHero and rails_performance are mounted behind admin-only route constraints.
- WebSocket connections authenticate from the encrypted session cookie, and each user only streams their own
  invoice results.
- Webhooks use a constant-time shared-secret check, and outbound requests built from webhook data only go to the
  vendor's API host ([ShipStation](../shipstation-integration/README.md#never-following-an-untrusted-url)).
- The QuickBooks OAuth `state` is stored server-side, expires after 10 minutes, and is single-use.

## Secrets

Secrets never live in the repository. Production reads them from environment variables and encrypted Rails
credentials. The `DATABASE_URL` footgun (Rails prefers it in every environment, so a developer could edit production
by accident) is avoided by using a separate `PRODUCTION_DATABASE_URL` for deliberate production access. Brakeman
(with a reviewed ignore file) and bundler-audit run as part of the development workflow.

## Background jobs and scheduling

- **Sidekiq** runs with concurrency 10 and weighted queues: `quickbooks: 3`, `shipstation: 3`, `mailers: 2`,
  `default: 1` ([config](code/sidekiq.yml)). An integration that slows down can't stall email or other work.
- **sidekiq-cron** loads six jobs from one [schedule file](code/schedule.yml): auto clock-out, workday creation,
  QuickBooks token keepalive, reference data, customer balances, and PgHero snapshots.
- **Job conventions:** jobs take ids rather than records; retries are explicit (`retry_on` specific error classes
  with polynomial backoff, `discard_on RecordNotFound`); scheduled jobs are idempotent; and failures that need a human
  are sent to admins by email from production only.

## Backups

Admins can create a full database backup from the admin page. It runs `pg_dump` (with an argument array, never a shell
string), attaches the dump to Active Storage on S3, and keeps the 10 most recent. Restoring is a single
`psql -d $NEW_DATABASE_URL < backup.sql`, with helper scripts for pulling a backup down.

## Observability

- **Query log tags** label every SQL statement with its controller, action, or job.
- **PgHero** with five-minute snapshots and a permanent daily rollup, so slow queries can be tracked over months
  ([details](../query-performance/README.md#tooling)).
- **rails_performance** for request timing, and **rack-mini-profiler** in development.
- **Prosopite** for N+1 detection in development and test.
- **paper_trail** version history on important models, searchable through `jsonb` GIN indexes.

## Code

| File | What to look at |
|---|---|
| [code/bot_protection.rb](code/bot_protection.rb) | Edge filtering middleware |
| [code/rack_attack.rb](code/rack_attack.rb) | Throttles and safelists |
| [code/content_security_policy.rb](code/content_security_policy.rb), [code/secure_headers.rb](code/secure_headers.rb) | Headers and CSP |
| [code/sidekiq.yml](code/sidekiq.yml), [code/schedule.yml](code/schedule.yml) | Queues and cron |
| [code/prosopite.rb](code/prosopite.rb), [code/capture_query_stats_job.rb](code/capture_query_stats_job.rb) | Query monitoring |
