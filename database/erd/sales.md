# ERD: Sales and CRM

[Back to database design](../README.md)

Contacts are everyone Piccolo sells to or works with: stores, distributors, individuals, events. Sales reps log
interactions and schedule follow-up calls. Orders come from manual entry or ShipStation webhooks, and become
QuickBooks invoices.

```mermaid
erDiagram
    USERS ||--o{ CONTACTS : "sales rep for"
    CONTACTS ||--o{ CONTACTS : "distributor for"
    CONTACTS ||--o{ INTERACTIONS : "has"
    USERS ||--o{ INTERACTIONS : "logged"
    CONTACTS ||--o{ ORDERS : "places"
    ORDERS ||--o{ ORDER_ITEMS : "contains"
    RECIPES ||--o{ ORDER_ITEMS : "sold as"
    ORDERS ||--o{ BOXES : "ships in"
    ORDERS ||--o{ ORDER_RECIPE_TOTALS : "summarized by (view)"
    TAGS ||--o{ TAGGINGS : "applied as"

    CONTACTS {
        bigint id PK
        string name "GIN trigram index for fuzzy search"
        string nickname
        int kind "enum"
        int status "enum, indexed with kind"
        bigint user_id FK "sales rep"
        bigint distributor_contact_id FK "self reference"
        date next_call
        int pricing_scheme "enum"
        int quickbooks_id
        decimal quickbooks_balance "DESC NULLS LAST index"
        jsonb quickbooks_balance_buckets "aging buckets"
        jsonb metadata
    }
    INTERACTIONS {
        bigint id PK
        bigint contact_id FK
        bigint user_id FK
        int kind "enum"
        text note
    }
    ORDERS {
        bigint id PK
        bigint contact_id FK "indexed with ship_date"
        date ship_date "DESC NULLS LAST index"
        int shipping_method "enum"
        string ship_station_id UK
        string quick_books_invoice_number
        string qb_sync_status
        text qb_sync_error
        datetime qb_sync_started_at "claim for idempotent sends"
        jsonb ship_station_order_payload
    }
    ORDER_ITEMS {
        bigint id PK
        bigint order_id FK
        bigint recipe_id FK
        int size "enum: cases, jars, 1 gal, 5 gal"
        float quantity
    }
    ORDER_RECIPE_TOTALS {
        bigint order_id "composite primary key"
        bigint recipe_id "composite primary key"
        float cases
        float jars
        float bulk_1gal
        float bulk_5gal
        float case_equivalents
        boolean has_bulk_items
    }
    BOXES {
        bigint id PK
        bigint order_id FK
        int size "enum"
        int weight
    }
    RECIPES {
        bigint id PK
        string code UK
    }
    USERS {
        bigint id PK
        string email UK
    }
    TAGS {
        bigint id PK
        string name UK
    }
    TAGGINGS {
        bigint id PK
        bigint tag_id FK
        string taggable_type "polymorphic"
        bigint taggable_id "polymorphic"
        text value "e.g. Promo: Spring"
    }
```

## Why it's shaped this way

- **Order sync state lives on the order.** `qb_sync_status`, `qb_sync_error`, `qb_synced_at`, and `qb_sync_started_at`
  make every QuickBooks send observable from the order page, and `qb_sync_started_at` doubles as the atomic claim
  that prevents concurrent sends ([QuickBooks deep dive](../../quickbooks-integration/README.md#idempotency-in-three-layers)).
- **Raw webhook payloads are kept** (`ship_station_order_payload`, plus a `webhook_payloads` table), so a parsing bug
  can be fixed and the payload replayed without asking ShipStation to resend.
- **`order_recipe_totals` is a SQL view** (via Scenic) with a composite primary key `(order_id, recipe_id)`. It's
  backed by a read-only model and preloaded like any association. See [views/](../views/order_recipe_totals_v01.sql).
- **Fuzzy contact search** uses a `pg_trgm` GIN index on `contacts.name`, built concurrently.
- **Sort indexes match their `ORDER BY`.** `orders (ship_date DESC NULLS LAST, id DESC)` serves the default sort with a
  stable tiebreaker, and `contacts.quickbooks_balance DESC NULLS LAST` serves "who owes the most".
