# Architecture

[Back to overview](../README.md)

Piccolo is a monolithic Rails 7.1 app. One Puma process serves HTML (Hotwire), JSON (for the Elm apps), and
WebSockets (Action Cable). Sidekiq runs background and scheduled work, PostgreSQL is the source of truth, and Redis
backs Sidekiq, Action Cable, the cache, and rate limiting.

- [System context](#system-context)
- [Code organization](#code-organization)
- [Request lifecycle for a generic index page](#request-lifecycle-for-a-generic-index-page)
- [Background jobs](#background-jobs)
- [Deployment](#deployment)

## System context

```mermaid
flowchart TB
    subgraph clients [Clients]
        browser["Staff browsers: Turbo, Stimulus, Elm"]
        kiosk["Time clock kiosk"]
    end

    subgraph app [Piccolo on Render]
        puma["Puma: Rails app + Action Cable"]
        workers["Sidekiq workers"]
        cron["sidekiq-cron schedule"]
    end

    subgraph data [Data stores]
        pg[("PostgreSQL")]
        redis[("Redis")]
        s3[("S3: attachments + backups")]
    end

    subgraph external [Third-party services]
        qbo["QuickBooks Online"]
        ss["ShipStation"]
        mail["Mailgun"]
    end

    browser --> puma
    kiosk --> puma
    puma --> pg
    puma --> redis
    puma --> s3
    puma -->|enqueue| redis
    redis --> workers
    cron --> workers
    workers --> pg
    workers --> qbo
    workers --> mail
    workers -->|"broadcast results"| puma
    ss -->|webhooks| puma
    puma --> ss
```

## Code organization

Beyond the standard Rails directories, the app uses a few more:

| Directory | Purpose |
|---|---|
| `app/integrations/` | Third-party integrations, one namespace each (`QuickbooksIntegration`, `ShipStation`), split into `client/`, `adapter/`, `builder/`, and service objects |
| `app/presenters/` | Declarative presenters that describe each model's tables, summaries, tabs, filters, and forms |
| `app/models/dashboards/` | Plain Ruby objects for the dashboard catalog, series, widgets, and the widget builder |
| `app/subscribers/` | `ActiveSupport::Notifications` subscribers, wired up in one initializer |
| `app/middleware/` | Rack middleware, such as bot protection |
| `app/jobs/` | Sidekiq-backed ActiveJob classes, on weighted queues |
| `elm/src/` | Elm apps for the densest interactive screens, compiled into the asset pipeline |

## Request lifecycle for a generic index page

Most models don't have custom index or show actions. `ApplicationController` implements them once, and each
controller only declares its defaults: a default sorter, default filters, and the associations to preload.

```ruby
class BatchesController < ApplicationController
  set_default_sorter :by_date
  set_included_associations_index_page [:pack_dates, :phs, :recipe_variant, { verification: :user }, { recipe: :byproducts }]
  set_included_associations_show_page [:phs, :areas, :lot_usages, pack_dates: :recipe, recipe_variant: { recipe_amounts: :ingredient }]
end
```

```mermaid
sequenceDiagram
    participant B as Browser
    participant C as ApplicationController
    participant F as FilteredIndexing
    participant M as Model scopes
    participant P as Presenter
    participant V as Generic views

    B->>C: GET /batches?with_recipe=3&sort=by_date
    C->>F: get_default_scoped_records
    F->>F: apply the user's starred filter preset unless the request has its own filters
    F->>M: permit only the model's declared filter scopes, then chain them
    F->>M: includes(index associations + each model's to_s includes)
    F->>M: allowlisted sorter and validated direction
    C->>P: resolve BatchPresenter by convention
    C->>V: render the table section (paginated), with totals over the full filtered set
    V->>P: fields, flags, aggregations, custom display rows
    V-->>B: HTML (Turbo)
```

Filter params map onto scopes, but only scopes the model declares with `filter_with`. Sorting accepts only declared
sorters, and the direction only `asc` or `desc`, so the request can never pick an arbitrary method or column. Saved
filter presets let each user star a default view per page, which a partial unique index enforces.

## Background jobs

Sidekiq runs with concurrency 10 and weighted queues (`quickbooks: 3`, `shipstation: 3`, `mailers: 2`, `default: 1`),
so a burst of invoice work can't starve email delivery. Jobs take ids, never records, so a retry always works with
fresh data.

| Job | Schedule | What it does |
|---|---|---|
| `CreateQuickbooksInvoiceJob` | on demand | Sends one invoice, with polynomial backoff on throttling |
| `BatchQuickbooksInvoicesJob` | on demand | Sends many invoices over one connection, then re-queues throttled orders with staggered delays |
| `QuickbooksTokenKeepaliveJob` | nightly | Rotates OAuth tokens so they never expire from disuse, and emails admins if a reconnect is needed |
| `QuickbooksReferenceDataJob` | nightly | Caches the QuickBooks item catalog (name to id) so new products can be invoiced |
| `QuickbooksCustomerBalancesJob` | hourly | Saves each customer's open balance and aging buckets onto their contact |
| `CreateWorkdayJob` | 4 a.m. | Creates the day's time-tracking record for each employee |
| `ClockOutAllUsersJob` | 10 p.m. | Auto clock-out, flagged for supervisor review |
| `CaptureQueryStatsJob` | every 5 min | Snapshots `pg_stat_statements` for PgHero and rolls up daily stats |

## Deployment

The app and database are hosted on Render. The build runs `bundle install` and asset precompilation, a pre-deploy
step runs migrations, and Puma runs as a single process with 5 threads. Two more threads serve `load_async` queries,
so the database pool is sized to 7 (`RAILS_MAX_THREADS + ASYNC_QUERY_CONCURRENCY`). Secrets come from environment
variables and encrypted Rails credentials, and never live in the repository.
