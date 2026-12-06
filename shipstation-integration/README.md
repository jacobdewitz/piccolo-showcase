# ShipStation integration

[Back to overview](../README.md)

Online-store orders flow from the website to ShipStation, which sends Piccolo webhooks. Piccolo then creates or updates
the order, its line items, and the customer (creating a contact if needed). Staff can also push wholesale orders *to*
ShipStation, and pull the latest label and tracking data for any order.

The integration follows the same layering as the [QuickBooks integration](../quickbooks-integration/README.md): a
gateway client, declarative adapters, and service objects, plus webhook handlers.

- [Webhook flow](#webhook-flow)
- [Authenticating webhooks](#authenticating-webhooks)
- [Never following an untrusted URL](#never-following-an-untrusted-url)
- [Race-safe upserts](#race-safe-upserts)
- [Declarative adapters](#declarative-adapters)
- [Code](#code)

## Webhook flow

```mermaid
sequenceDiagram
    participant SS as ShipStation
    participant W as WebhooksController
    participant DB as Postgres
    participant D as Dispatcher
    participant H as Handler (OrderNotify / ShipNotify)
    participant C as Client
    participant U as Orders::Upsert

    SS->>W: POST /webhooks/shipstation?token=...
    W->>W: secure_compare(token)
    W->>DB: save raw WebhookPayload (replayable)
    W->>D: dispatch by resource_type
    D->>H: HANDLERS lookup
    H->>C: fetch_resource(resource_url)
    C->>C: allow only https://ssapi.shipstation.com:443, no userinfo
    C->>SS: GET relative path with our credentials
    SS-->>C: orders JSON
    H->>U: one upsert per order (lock, savepoint, retry once on conflict)
    W-->>SS: 200 (errors are logged, not raised)
```

ShipStation's V1 webhooks don't contain the data, only a `resource_url` to fetch it from. The
[`Dispatcher`](code/webhooks/dispatcher.rb) maps each `resource_type` to a handler class (a strategy table), and every
handler subclasses [`Handler`](code/webhooks/handler.rb), a template method that fetches the URL and then calls
`handle(data)`. Handler errors are logged rather than raised so ShipStation still gets a success response, which
avoids retry storms. Because the payload is already saved, it can be replayed after a fix.

## Authenticating webhooks

ShipStation can't sign webhooks, so the webhook URL configured in ShipStation carries a shared secret, which is
compared in constant time:

```ruby
def verify_shipstation_token!
  expected = ENV['SHIPSTATION_WEBHOOK_TOKEN'].presence ||
             Rails.application.credentials.dig(:shipstation, :webhook_token).presence
  provided = params[:token].to_s
  return if expected && ActiveSupport::SecurityUtils.secure_compare(provided, expected)

  Rails.logger.warn 'Rejected ShipStation webhook with a missing or invalid token'
  head :unauthorized
end
```

## Never following an untrusted URL

The `resource_url` comes from the request body, and the follow-up request carries **our API credentials**. Following
it blindly would be a server-side request forgery (SSRF) hole and could leak credentials to any host. The client only
follows URLs that are HTTPS, on ShipStation's API host, on port 443, and without userinfo. Even then it only uses the
**relative path**, so HTTParty can't be pointed at another host:

```ruby
# Returns a relative path so HTTParty can't be redirected to another host via an absolute URL
def ship_station_resource_path(url)
  uri = URI.parse(url.to_s)
  unless uri.is_a?(URI::HTTPS) && uri.host == SHIPSTATION_HOST && uri.userinfo.nil? && uri.port == 443
    Rails.logger.warn "Ignoring ShipStation webhook resource_url with unexpected host: #{url.inspect}"
    return
  end

  [uri.path.presence || '/', uri.query].compact.join('?')
rescue URI::InvalidURIError
  Rails.logger.warn "Ignoring malformed ShipStation webhook resource_url: #{url.inspect}"
  nil
end
```

Tests cover lookalike hosts and userinfo tricks, such as `https://ssapi.shipstation.com@evil.example`.

## Race-safe upserts

For a new store order, ShipStation sends the "order" and "order item" webhooks at nearly the same moment, and both try
to create the same order. A unique index on `orders.ship_station_id` guarantees only one row. The upsert takes a row
lock inside a **savepoint** (so it also works when it's called inside an outer transaction), and retries once if it
loses the insert race:

```ruby
def call
  attempts = 0
  begin
    # A savepoint, so the retry still works when we're inside another transaction
    ::Order.transaction(requires_new: true) do
      # The order and item webhooks for a new order arrive together, so lock to update them one at a time
      order = ::Order.lock.find_or_initialize_by(ship_station_id: @ship_station_order.ship_station_order_id)
      order.update_with_ship_station_data!(@ship_station_order, create_order_items: @create_order_items)
      order
    end
  rescue ActiveRecord::RecordNotUnique
    # The other webhook created the order first, so the retry finds and updates it
    attempts += 1
    retry if attempts < RETRY_LIMIT
    raise
  end
end
```

## Declarative adapters

Adapters wrap ShipStation JSON with a small `field` DSL, so each resource's mapping from ShipStation keys to our names
(and types) lives in one place. V1 timestamps have no offset and are in Pacific time, which the `:time` cast handles
once for every field:

```ruby
CASTS = {
  string: ->(value) { value&.to_s },
  integer: ->(value) { ActiveModel::Type::Integer.new.cast(value) },
  decimal: ->(value) { ActiveModel::Type::Decimal.new.cast(value) },
  date: ->(value) { ActiveModel::Type::Date.new.cast(value) },
  time: ->(value) { ActiveSupport::TimeZone[TIME_ZONE].parse(value.to_s) if value.present? },
  address: ->(value) { Address.from_ship_station(value) },
  weight: ->(value) { Weight.from_ship_station(value) }
  # ...
}.freeze

def self.field(name, key, type = nil)
  path = Array(key)
  cast = type && CASTS.fetch(type)

  define_method(name) do
    value = raw_data.dig(*path)
    cast ? cast.call(value) : value
  end
end
```

Payloads missing required fields raise `InvalidPayload` when they're wrapped, not halfway through saving.

## What's next

- Move webhook dispatch onto the dedicated `shipstation` Sidekiq queue, so the endpoint only verifies, stores, and
  enqueues.
- Add ShipStation's V2 API (API-key auth). The adapters are already structured so V2 can declare its own field set.

## Code

| File | What to look at |
|---|---|
| [code/webhooks_controller.rb](code/webhooks_controller.rb) | Token check, payload storage |
| [code/webhooks/dispatcher.rb](code/webhooks/dispatcher.rb) | Strategy table, logged-not-raised errors |
| [code/webhooks/handler.rb](code/webhooks/handler.rb), [order_notify.rb](code/webhooks/order_notify.rb), [ship_notify.rb](code/webhooks/ship_notify.rb) | Template method handlers |
| [code/client.rb](code/client.rb) | Gateway, SSRF-safe resource fetching |
| [code/orders/upsert.rb](code/orders/upsert.rb), [code/orders/pull.rb](code/orders/pull.rb) | Service objects |
| [code/adapter/](code/adapter) | `field` DSL, list responses, payload validation |
