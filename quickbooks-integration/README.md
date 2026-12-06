# QuickBooks Online integration

[Back to overview](../README.md)

Staff create QuickBooks invoices straight from orders, either one at a time from an order's page or many at once from
the pick sheet at the end of a shipping day. Piccolo also pulls data the other way: the QuickBooks item catalog
(nightly) and every customer's open balance with aging buckets (hourly), which feed sorting and a dashboard widget.

This is the part of Piccolo I'm proudest of. I rebuilt it around a few goals:

1. **Never create a duplicate invoice**, even when a request times out after QuickBooks already saved it, a worker
   dies mid-send, or two people click Send at the same moment.
2. **Fail usefully.** Problems a user can fix (a missing customer name or pricing scheme, an unmapped product) say
   exactly what to fix. Problems nobody can fix right now (throttling, outages) retry on their own. Problems an admin
   must fix (revoked credentials) stop the batch and alert the admins.
3. **Keep QuickBooks' quirks at the edge.** The rest of the app never sees a gem exception, an XML report, or a
   QuickBooks item-naming rule.
4. **Give immediate feedback** in the browser while the work runs in the background.

- [Architecture](#architecture)
- [Sending an invoice, end to end](#sending-an-invoice-end-to-end)
- [Error handling](#error-handling)
- [Idempotency in three layers](#idempotency-in-three-layers)
- [Batches](#batches)
- [OAuth token lifecycle](#oauth-token-lifecycle)
- [Real-time results with pub/sub and Action Cable](#real-time-results-with-pubsub-and-action-cable)
- [Testing](#testing)
- [What I'm expanding next](#what-im-expanding-next)
- [Code index](#code-index)

## Architecture

```mermaid
flowchart TB
    subgraph entry [Entry points]
        controller["OrdersController: 202 Accepted"]
        cron["sidekiq-cron"]
    end

    subgraph jobs [Jobs: retries and scheduling]
        single["CreateQuickbooksInvoiceJob"]
        batch["BatchQuickbooksInvoicesJob"]
        sched["Keepalive / ReferenceData / CustomerBalances jobs"]
    end

    subgraph services [Service objects: one use case each]
        create["Invoices::CreateInvoice"]
        batchsvc["Invoices::BatchInvoices"]
        balances["CustomerBalanceUpdater"]
    end

    subgraph domain [Translation]
        builder["Builder::Invoice: validate and assemble"]
        adapters["Adapter::Invoice / Order / OrderItem / Customer"]
    end

    subgraph gateway [Gateway]
        clients["Client::Invoice / Customer / Item"]
        base["Client::Base: error translation"]
        svc["Service: authenticated gem session"]
        oauth["QuickbooksOauth on IntuitAccount"]
    end

    qbo["QuickBooks Online API"]
    bus["ActiveSupport::Notifications"]
    sub["NotifyUserOfInvoiceResults"]
    cable["InvoicesChannel"]

    controller --> single
    controller --> batch
    cron --> sched
    single --> create
    batch --> batchsvc --> create
    sched --> balances
    create --> builder --> adapters
    builder --> clients
    create --> clients
    balances --> clients
    clients --> base --> svc --> oauth --> qbo
    single -->|instrument| bus
    batch -->|instrument| bus
    bus --> sub --> cable
```

| Pattern | Where | Why |
|---|---|---|
| **Gateway** with error translation | [`Client::Base`](code/client/base.rb) and its subclasses | One place maps every gem and network exception onto four app errors. Callers never `rescue Quickbooks::...`. |
| **Template method** | `Client::Base#create_service`, `Adapter::Base#populate_fields`, `Builder::Base#build` | Subclasses must provide the one varying step. The base raises `NotImplementedError` otherwise. |
| **Adapter** / anti-corruption layer | [`Adapter::Invoice`](code/adapter/invoice.rb), [`Order`](code/adapter/invoice/order.rb), [`OrderItem`](code/adapter/invoice/order_item.rb), [`Customer`](code/adapter/customer.rb) | Converts Piccolo concepts (jars, cases, pricing schemes, recipe codes) into QuickBooks items and lines, so the domain model doesn't bend to QuickBooks. |
| **Builder** | [`Builder::Invoice`](code/builder/invoice.rb) | Validates first (no network calls for invalid orders), then fetches the customer and live item prices in one `IN (...)` query, then has the adapter fill in fields. |
| **Service objects** with value results | [`Invoices::CreateInvoice`](code/invoices/create_invoice.rb), [`BatchInvoices`](code/invoices/batch_invoices.rb), [`CustomerBalanceUpdater`](code/customer_balance_updater.rb) | `.call` returns an immutable `Data.define` result with a predicate per status (`synced?`, `retrying?`). |
| **Single source of truth for states** | [`SyncStatus`](code/sync_status.rb) | Every status, notification level, and user-facing message lives in one module. |
| **Pub/sub** | [`event_subscribers.rb`](code/pubsub/event_subscribers.rb), [`NotifyUserOfInvoiceResults`](code/pubsub/notify_user_of_invoice_results.rb) | Jobs publish results without knowing who listens. Notification is decoupled from sending. |
| **Background jobs** | [`jobs/`](code/jobs) | Retries with backoff, a dedicated weighted `quickbooks` queue, and jobs that take ids only. |

## Sending an invoice, end to end

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant C as OrdersController
    participant J as CreateQuickbooksInvoiceJob
    participant S as CreateInvoice
    participant DB as Postgres
    participant B as Builder::Invoice
    participant Q as QuickBooks
    participant N as Notifications + subscriber
    participant AC as InvoicesChannel

    U->>C: POST /orders/:id/invoice
    C->>J: perform_later(order_id, user_id)
    C-->>U: 202 Accepted
    J->>S: call(order, request_id: job_id)
    S->>DB: UPDATE orders SET qb_sync_started_at = now() WHERE id = ? AND (unclaimed OR stale)
    alt another send holds the claim
        S-->>J: Result(skipped)
    else claimed
        opt order already has an invoice number
            S->>Q: GET invoice/:id (404 means build a new one)
        end
        S->>B: build
        B->>B: validate! (raises UserFixable with a precise message)
        B->>Q: find customer (stored id, then name strategies)
        B->>Q: SELECT * FROM Item WHERE Id IN (...)
        S->>Q: POST invoice?requestid=... (or sparse update)
        Q-->>S: saved invoice
        S->>DB: save invoice number, status synced, QuickBooks customer id
        S->>DB: release claim (ensure)
        S-->>J: Result(synced, created)
    end
    J->>N: instrument('qb_invoice_result')
    N->>AC: broadcast_to(user, text, level, orders)
    AC-->>U: toast on the pick sheet
```

The core of the service object: every path records an outcome on the order, and the claim is always released.

```ruby
def call
  return result(SyncStatus::SKIPPED, message: SyncStatus::ALREADY_SENDING) unless claim_order

  begin
    saved_invoice, action = push_invoice
    @order.update_columns(quick_books_invoice_number: saved_invoice.id)
    @order.record_qb_sync!(SyncStatus::SYNCED)
    save_customer_id(saved_invoice)
    result(SyncStatus::SYNCED, action:, invoice_id: saved_invoice.id)

  rescue Errors::Transient => e
    @order.record_qb_sync!(SyncStatus::RETRYING, error: e.message)
    raise e

  rescue QuickbooksOauth::AuthenticationError => e
    @order.record_qb_sync!(SyncStatus::FAILED, error: e.message)
    raise e

  rescue Errors::Error => e
    failure(e.message)

  rescue StandardError => e
    Rails.error.report(e, context: { order_id: @order.id })
    failure(SyncStatus.unexpected_error(e))

  ensure
    release_claim
  end
end
```

Full file: [code/invoices/create_invoice.rb](code/invoices/create_invoice.rb)

## Error handling

The gateway translates everything into four error classes, and each one has a clear owner:

| Error | Raised for | Who deals with it |
|---|---|---|
| `Errors::Transient` | HTTP 429, throttling, 503, timeouts, connection failures, stale `SyncToken` (code 5010) | The **job**: retry with polynomial backoff and the same request id |
| `Errors::NotFound` | Gem `NotFound`, QuickBooks code 610 | The **service**: for example, recreate an invoice deleted in QuickBooks |
| `Errors::UserFixable` | Raised by the builder: no contact, no pricing scheme, unmapped items, missing reference data | The **user**: the message says exactly what to change in Piccolo |
| `Errors::RequestFailed` | Anything else QuickBooks rejects | The **user or developer**: shown and logged |
| `QuickbooksOauth::AuthenticationError` | Credentials rejected even after a refresh | An **admin**: reconnect from the admin page (emailed by the keepalive job) |

The rule for raising versus recording: errors that would affect *every other order too* (throttling, revoked
credentials) are recorded on the order and then **raised**, so the caller can stop or retry. Errors specific to one
order are recorded and returned as a failed result. Unexpected exceptions are reported to `Rails.error` and also
returned as a failure, so one bad order never crashes a batch.

The client deliberately **never retries by itself**. An immediate retry makes throttling worse, and only the job
knows whether a retry is safe.

```ruby
rescue *TRANSIENT_ERRORS => e
  log_failure(description, e)
  raise Errors::Transient, SyncStatus.qb_busy(e)

rescue Quickbooks::IntuitRequestException => e
  message = [e.message, e.detail].compact_blank.uniq.join(' - ')
  case e.code.to_s
  when OBJECT_NOT_FOUND_CODE then raise Errors::NotFound, message
  when STALE_OBJECT_CODE then raise Errors::Transient, message
  else raise Errors::RequestFailed, message
  end
```

## Idempotency in three layers

```mermaid
flowchart LR
    send["Send invoice for order"] --> claim{"Atomic claim: UPDATE ... WHERE unclaimed or stale"}
    claim -->|"0 rows"| skipped["Skipped: already sending"]
    claim -->|"1 row"| existing{"Order has invoice number?"}
    existing -->|yes| update["Sparse update of that invoice"]
    existing -->|no| create["Create with requestid"]
    create --> replay{"QuickBooks saw this requestid before?"}
    replay -->|yes| original["Returns the original invoice"]
    replay -->|no| fresh["New invoice"]
```

1. **QuickBooks `requestid`.** QuickBooks returns the original record when it sees a request id again. A single send
   uses the ActiveJob `job_id`, which stays the same across retries. A batch derives each order's id with
   `MD5("#{batch_job_id}-#{order_id}")` (32 characters, under QuickBooks' 50-character limit), so when a throttled
   order is re-queued as its own job, it reuses the exact id the batch tried.
2. **An atomic database claim.** A conditional `update_all` on `qb_sync_started_at` means only one worker can hold an
   order. A claim older than five minutes counts as abandoned by a dead worker and can be taken over. There's no
   long-lived lock and no lock held across network calls.
3. **Create versus update.** An order that already has an invoice gets a sparse update with the current `SyncToken`.
   The old invoice number stays on the order until the new save succeeds, so failing halfway never loses track of an
   invoice.

## Batches

[`BatchInvoices`](code/invoices/batch_invoices.rb) sends orders one at a time over a single shared `IntuitAccount`.
That keeps the app under QuickBooks' concurrent-request limit and refreshes tokens at most once per batch. As soon as
one error would affect every remaining order, the batch **halts** instead of hammering QuickBooks:

```mermaid
flowchart TB
    next["Next order"] --> halted{"Batch halted?"}
    halted -->|yes| mark["Mark with the halt status, no QuickBooks call"]
    halted -->|no| send["CreateInvoice.call"]
    send -->|"synced / failed / skipped"| next
    send -->|Transient| haltRetry["Halt: this order and the rest are RETRYING"]
    send -->|AuthenticationError| haltFail["Halt: this order and the rest are FAILED"]
    haltRetry --> next
    haltFail --> next
    mark --> next
```

The batch job then re-queues every `RETRYING` order as its own `CreateQuickbooksInvoiceJob`, staggered at
15 seconds plus 5 seconds per position, so the retries don't arrive at QuickBooks all at once:

```ruby
results.select(&:retrying?).each_with_index do |result, index|
  request_id = QuickbooksIntegration::Invoices::BatchInvoices.request_id_for(job_id, result.order.id)
  CreateQuickbooksInvoiceJob.set(wait: RETRY_DELAY + (index * RETRY_SPACING))
                            .perform_later(result.order.id, user_id:, request_id:)
end
```

When a single job runs out of retries, `retry_on`'s block marks the order failed with a "gave up after N tries" message
and still publishes the result, so the user is never left waiting on a spinner.

## OAuth token lifecycle

Intuit **rotates refresh tokens**: every refresh returns a new refresh token, and the old one stops working. If two
jobs refresh at the same time, the one that saves second can store a dead token and force an admin to reconnect.
[`QuickbooksOauth`](code/oauth/quickbooks_oauth.rb) prevents that:

- `refresh_token!` runs inside `with_lock`, which takes a row lock **and reloads the row**. If the reloaded token is
  valid and differs from the one that was just rejected, another process already refreshed it, so the job uses that
  token instead of refreshing again.
- `perform_authenticated_request` refreshes an expired token before the call, and if QuickBooks rejects a token
  mid-request, it refreshes and retries **once** (`MAX_AUTH_ATTEMPTS = 2`). That retry is safe because a rejected
  request never touched QuickBooks data.
- `QuickbooksTokenKeepaliveJob` refreshes nightly, so the roughly 100-day refresh token never expires during quiet
  stretches. It also emails admins when access will lapse within 14 days or a refresh is refused, *before* someone
  tries to send invoices.
- The connect flow stores the OAuth `state` in the database with a 10-minute expiry and makes it single-use. The
  callback rejects any company id other than the configured one.

```ruby
def refresh_token!(rejected_token: nil)
  require_oauth!

  with_lock do
    @oauth_access_token = create_oauth_access_token
    refreshed_elsewhere = rejected_token && valid_token? && @oauth_access_token.token != rejected_token
    refresh_and_save_token! unless refreshed_elsewhere
  end
end
```

## Real-time results with pub/sub and Action Cable

Jobs don't know about the UI. They publish an event, and one initializer lists every subscriber:

```ruby
ActiveSupport::Notifications.subscribe('qb_invoice_result') do |event|
  NotifyUserOfInvoiceResults.single(**event.payload)
end

ActiveSupport::Notifications.subscribe('qb_invoice_batch_result') do |event|
  NotifyUserOfInvoiceResults.batch(**event.payload)
end
```

The subscriber groups results by their heading (so "Failed: QuickBooks rejected our credentials" is explained once for
twenty orders), sorts the most pressing groups first, and broadcasts on the user's own `InvoicesChannel` stream. The
WebSocket connection is authenticated from the encrypted session cookie. A failed broadcast is logged but never fails
the job, because by then the invoices are already sent.

## Testing

The QuickBooks code has 16 test files: the services, builder, adapters, OAuth, sync statuses, balances, every job, the
subscriber, the channel, and the mailer. QuickBooks is stubbed with WebMock, but the XML responses are generated from
real `quickbooks-ruby` model objects, so they parse exactly like production responses
([test helper](code/test/quickbooks_test_helper.rb)). Some representative tests:

- [creates the invoice, sends the request id, and saves the matched customer id](code/test/create_invoice_test.rb)
- updates an existing invoice with a sparse update and its current `SyncToken`
- creates a new invoice when the old one was deleted in QuickBooks (error 610)
- marks the order retrying and keeps the old invoice number when throttled
- skips while another send holds the claim, and takes over a stale claim
- [uses a token another process just refreshed instead of refreshing again](code/test/quickbooks_oauth_test.rb)

## What I'm expanding next

The integration started as one-way (Piccolo to QuickBooks invoices). I'm turning it into a two-way sync:

- **Done:** hourly customer balances. `CustomerBalanceUpdater` parses the Aged Receivable Detail report's XML directly,
  because the gem's row helper drops customer ids. It matches balances to contacts by QuickBooks id first, then by
  name only when exactly one contact has that name, so a balance can never land on the wrong contact. All writes happen
  in one transaction, and customers who have paid everything off are zeroed. Balances drive contact sorting, filters,
  and a dashboard widget.
- **Done:** nightly item reference data, so new products can be invoiced without a deploy.
- **Next:** read-side adapters (QuickBooks to Piccolo) for invoices and payments, feeding receivables and sales
  dashboards. Then pricing variants for more customer price lists.

## Code index

| File | What to look at |
|---|---|
| [invoices/create_invoice.rb](code/invoices/create_invoice.rb) | Claim, outcome recording, create versus update |
| [invoices/batch_invoices.rb](code/invoices/batch_invoices.rb) | Halting, derived request ids |
| [client/base.rb](code/client/base.rb) | Error translation, idempotent create |
| [client/customer.rb](code/client/customer.rb) | Customer matching strategies, report XML parsing |
| [client/item.rb](code/client/item.rb), [client/invoice.rb](code/client/invoice.rb) | Thin typed clients |
| [builder/invoice.rb](code/builder/invoice.rb) | Validate-then-fetch build |
| [adapter/](code/adapter) | Piccolo-to-QuickBooks mapping (mapping tables generalized) |
| [service.rb](code/service.rb), [oauth/quickbooks_oauth.rb](code/oauth/quickbooks_oauth.rb) | Authenticated sessions, token rotation |
| [sync_status.rb](code/sync_status.rb) | States and messages |
| [customer_balance_updater.rb](code/customer_balance_updater.rb) | Safe matching, transactional sync |
| [jobs/](code/jobs) | Retry policy, staggered re-queues, keepalive alerts |
| [pubsub/](code/pubsub) | Subscribers, channel, authenticated connection |
| [test/](code/test) | WebMock helper, service and OAuth tests |
