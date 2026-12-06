# Piccolo: a production, sales, and operations platform

**Piccolo** is a Ruby on Rails application that runs day-to-day operations for a worker-owned fermented foods
manufacturer. It tracks what gets fermented, prepped, and packed, and which ingredient lots went into each batch
(full lot traceability for food-safety audits). It also handles recipes, inventory, customer relationship management,
wholesale and online orders, QuickBooks invoicing, analytics dashboards, and employee time tracking for payroll.

I've been the sole developer on Piccolo since early 2023. It was originally built by a developer at a software
co-op; since taking it over, I've written more than half of its ~4,100 commits. That work includes the QuickBooks and
ShipStation integrations, the dashboards, the time tracking system, the security hardening, inline editing, and most
of the database and query-performance work described here.

> This repo is a curated showcase, not the application itself. The code excerpts are trimmed, and business-specific
> details are replaced with generic examples. See [NOTICE.md](NOTICE.md).

---

## Contents

| Area | What it shows |
|---|---|
| [QuickBooks integration](#quickbooks-integration) | Layered integration architecture, idempotent retries, OAuth token rotation, pub/sub to WebSockets |
| [Database design](#database-design) | Domain model ERDs, constraint-driven integrity, zero-downtime migrations |
| [Query performance](#query-performance) | Aggregate-loading scopes, a declarative eager-loading convention, `load_async`, generated columns, SQL views |
| [Presenter DSL](#presenter-dsl) | A small DSL that drives every index table, filter, aggregation, and inline edit |
| [Dashboards](#dashboards) | User-configurable chart and list widgets backed by an allowlisted query catalog |
| [Time tracking](#time-tracking) | Clock in/out, breaks, pay periods, supervisor approval, scheduled jobs |
| [ShipStation integration](#shipstation-integration) | Webhooks, SSRF-safe fetching, race-safe upserts |
| [Frontend](#frontend) | Hotwire (Turbo + Stimulus), Elm apps, Action Cable |
| [Security and operations](#security-and-operations) | Rate limiting, bot filtering, CSP, backups, Sidekiq, observability |
| [Testing](#testing) | ~800 Minitest tests, stubbed third-party APIs |
| [Roadmap](#roadmap) | What I'm building next |

## At a glance

- **Stack:** Ruby on Rails 7.1, PostgreSQL, Redis, Sidekiq (with sidekiq-cron), Hotwire (Turbo + Stimulus), Elm,
  Action Cable, Active Storage on S3. Hosted on Render.
- **Integrations:** QuickBooks Online (OAuth 2.0), ShipStation (REST and webhooks), AWS S3, Mailgun.
- **Tooling:** PgHero, Prosopite (N+1 detection), rails_performance, strong_migrations, Brakeman, bundler-audit,
  rack-mini-profiler.

| By the numbers | |
|---|---|
| Ruby in `app/` | ~19,800 lines |
| Elm | ~10,700 lines across 27 modules |
| Models / controllers / presenters | ~60 / 69 / 47 |
| Migrations | 203 |
| Tests | 125 test files, ~800 test cases |
| Commits | 4,100+ (2,400+ mine) |

### System context

```mermaid
flowchart LR
    users["Staff browsers"] -->|"HTTPS: Turbo, Stimulus, Elm"| rails["Rails app (Puma)"]
    users <-->|WebSocket| cable["Action Cable"]
    rails --> pg[("PostgreSQL")]
    rails --> redis[("Redis")]
    rails -->|enqueue| sidekiq["Sidekiq workers + cron"]
    sidekiq --> pg
    sidekiq --> redis
    sidekiq -->|"OAuth 2.0 REST"| qbo["QuickBooks Online"]
    sidekiq -->|publish| cable
    shipstation["ShipStation"] -->|webhooks| rails
    rails -->|REST| shipstation
    rails --> s3[("S3: files and DB backups")]
```

More detail: [architecture/](architecture/README.md)

---

## QuickBooks integration

Staff create QuickBooks invoices from orders, one at a time or in batches from the pick sheet. The integration is
built in layers, so each piece has one job and can be tested on its own:

- A **gateway/client** layer wraps the QuickBooks API and translates every gem and network exception into a small
  error hierarchy (`Transient`, `NotFound`, `UserFixable`, `RequestFailed`).
- **Adapters** act as an anti-corruption layer that maps Piccolo orders to QuickBooks models.
- A **builder** validates the order and assembles the invoice.
- **Service objects** run the send and return `Data.define` results.
- **Sidekiq jobs** handle retries.
- **`ActiveSupport::Notifications`** publishes the results, and a **subscriber** pushes them to the user over Action
  Cable.

Sends are **idempotent at three levels**. The QuickBooks `requestid` stays the same across retries. An atomic
database claim stops two sends from racing each other. And an existing invoice gets a sparse update instead of a
second create. OAuth refresh tokens rotate, so token refreshes run under a row lock, and a nightly job keeps the
connection alive and emails admins before access lapses.

```mermaid
flowchart LR
    ui["Pick sheet / order page"] --> job["Sidekiq job"]
    job --> service["CreateInvoice service"]
    service --> builder["Invoice builder"]
    builder --> adapter["Adapters"]
    builder --> client["Client gateway"]
    service --> client
    client --> qbo["QuickBooks API"]
    job -->|instrument| bus["ActiveSupport::Notifications"]
    bus --> subscriber["Subscriber"]
    subscriber --> cable["Action Cable"]
    cable --> ui
```

Deep dive, with sequence diagrams and code: [quickbooks-integration/](quickbooks-integration/README.md)

## Database design

Piccolo's schema models the whole chain from supplier to finished product: purchases become ingredient lots, which are
prepped into prep lots and consumed by lot usages in batches, which are packed into product and sold on orders. I let
PostgreSQL enforce the rules that matter, instead of relying only on model validations:

- a **composite foreign key** guarantees that a batch's recipe variant belongs to the batch's recipe
- a **check constraint** requires a lot usage to draw from exactly one source (an ingredient lot or a prep lot)
- a **partial unique index** allows only one default filter preset per user per page
- an **expression unique index** makes variant names unique per recipe, ignoring case and surrounding whitespace

Schema changes on large tables follow an expand, backfill, validate pattern. For example, making eight pack-date
columns `NOT NULL` took four migrations: add a stored generated column, add `NOT VALID` check constraints, backfill
outside the DDL transaction, then validate and `SET NOT NULL`. That way no step holds a long, blocking table lock.

Deep dive, with per-domain ERDs and migrations: [database/](database/README.md)

## Query performance

Index pages show computed values (barrels remaining, pails remaining, total break time) for hundreds of rows. Instead
of computing those in Ruby per row, **`with_*_values` scopes** select them as correlated subqueries in the same
round trip, and each getter falls back to a query only when the value wasn't preloaded:

```ruby
scope :with_barrels_remaining_values, -> { select("batches.*", barrels_remaining_sql(name: 'barrels_remaining')) }

def barrels_remaining
  return self[:barrels_remaining] if has_attribute?(:barrels_remaining)

  self.class.where(id: id).pick(Arel.sql(self.class.barrels_remaining_sql)) || 0
end
```

Other techniques used:

- **Eager loading per controller:** each controller declares the associations its index and show pages need, and
  these are merged with whatever each model's `#to_s` reads.
- **`load_async`** runs independent dashboard queries in parallel, with the connection pool sized for it.
- **A stored generated column** and **a Scenic SQL view** that uses `FILTER` aggregates.
- **Tooling:** Prosopite catches N+1 queries in development and tests, and PgHero history is rolled up daily with an
  upsert.

Deep dive: [query-performance/](query-performance/README.md)

## Presenter DSL

Almost every model has the same kind of index page: a filtered, sortable table with totals, row highlighting, CSV
export, and editable cells. Rather than build each one by hand, a **presenter** declares the page, and a generic
controller and set of view partials render it:

```ruby
section :table do |table|
  table.field :to_s, :show_link, label: "Batch"
  table.field :barrels_remaining, :quantity
  table.aggregation :barrels_remaining, ->(batches) { batches.sum(&:barrels_remaining) }
  table.flag :auto_clocked_out, ->(wd) { wd.auto_clocked_out? }, priority: 2
end
```

Inline edits debounce in a Stimulus controller and send a `PATCH`. The server answers with a Turbo Stream that
re-renders just that row from the same presenter section, and the client puts the cursor back where it was. I extended
the original presenter core with flags, aggregations, custom display rows, and the inline-editing pipeline.

Deep dive: [presenter-dsl/](presenter-dsl/README.md)

## Dashboards

Users build their own dashboards from chart and list widgets: production over time, sales by recipe, upcoming sales
calls, customer balances, and more. Each widget is a **series** (model, date range, grouping, aggregation, filters)
plus a display. Every option has to be a key in an **allowlisted catalog**, so only catalog keys travel over the
wire, never column names or SQL. A single `WidgetBuilder` factory builds widgets from catalog presets, saved
configs, or both, and each widget declares which series methods it `requires`, which is checked when it's built.

Deep dive: [dashboards/](dashboards/README.md)

## Time tracking

Employees clock in and out from a kiosk page or their own device. Breaks, paid time off, and work categories are
tracked per day, and supervisors approve hours per pay period. Every change, whether it's a clock event, an edited
time, an edited break total, or an edited net-hours value, goes through **one `before_validation` pipeline**, so the
stored durations always match what was validated. Cron jobs create each day's records at 4 a.m. and auto clock-out
anyone still in at 10 p.m., with a flag for the supervisor.

Deep dive: [time-tracking/](time-tracking/README.md)

## ShipStation integration

Online orders flow from the website to ShipStation and then into Piccolo through webhooks. ShipStation can't sign
webhooks, so the endpoint checks a shared token with a constant-time comparison. Every payload is stored so it can
be replayed. The webhook only fetches its `resource_url` after validating the host, scheme, port, and userinfo,
which blocks SSRF and credential leaks. The order and order-item webhooks race each other, so upserts take a row lock
inside a savepoint and retry on `RecordNotUnique`.

Deep dive: [shipstation-integration/](shipstation-integration/README.md)

## Frontend

Most of the UI is server-rendered with **Hotwire**: more than 20 Turbo Frames, Turbo Stream responses that update
several regions of a page at once, and about 20 small Stimulus controllers. The densest screens (the pick sheet, starting
sheet, and packing sheet) are **Elm** applications, and invoice results reach the pick sheet through an Action Cable
socket bridged into an Elm port. New interactive work is moving to Rails-native pages for maintainability.

Deep dive: [frontend/](frontend/README.md)

## Security and operations

- **Middleware:** a custom bot-filtering middleware runs first and drops scanner traffic before it reaches Rails.
  Rack::Attack throttles logins, password resets, and the API.
- **Headers:** secure_headers sets HSTS and frame denial, and a nonce-based CSP is tested in integration tests.
- **Backups:** admin-triggered `pg_dump` backups go to S3 with retention.
- **Background jobs:** Sidekiq runs weighted queues, and sidekiq-cron runs six scheduled jobs.
- **Observability:** PgHero, rails_performance, query log tags, and Brakeman with bundler-audit.

Deep dive: [security-and-ops/](security-and-ops/README.md)

## Testing

There are about 800 Minitest tests across models, controllers, integrations, jobs, channels, mailers, middleware, and
subscribers. QuickBooks responses are stubbed with WebMock using XML generated from the real `quickbooks-ruby`
models, so stubs parse exactly like production responses. Tests cover idempotency, token rotation races, throttling,
SSRF attempts, privilege escalation, and the catalog allowlist.

Deep dive: [testing/](testing/README.md)

## Roadmap

- **Database functions and triggers** to recalculate derived rows (inventory and lot totals) automatically when
  their inputs change, instead of in application callbacks.
- **QuickBooks, going further:** two-way adapters (QuickBooks to Piccolo) for receivables and sales dashboards,
  building on the customer-balance sync that runs hourly today.
- **ShipStation:** move webhook dispatch onto its own Sidekiq queue.
- **Full traceability:** connect packed product to order items, completing the chain from supplier to customer.
- **CI:** run tests, Brakeman, and bundler-audit in GitHub Actions on every push.
- In-app developer tickets, and barcode scanner support.
