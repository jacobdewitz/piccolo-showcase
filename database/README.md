# Database design

[Back to overview](../README.md)

Piccolo runs on PostgreSQL, with about 60 tables, one SQL view, and the `pg_trgm` and `pg_stat_statements`
extensions. My guiding rule: **if a rule must always hold, the database enforces it**, through foreign keys, check
constraints, and unique indexes. Model validations still give users friendly messages, but they aren't the last line
of defense, because data also arrives through webhooks, background jobs, bulk `update_all` calls, and console fixes.

- [Domain overview](#domain-overview)
- [Entity-relationship diagrams](#entity-relationship-diagrams)
- [Integrity in the schema](#integrity-in-the-schema)
- [Indexes that match the queries](#indexes-that-match-the-queries)
- [Zero-downtime migrations](#zero-downtime-migrations)
- [SQL view: order recipe totals](#sql-view-order-recipe-totals)

## Domain overview

```mermaid
erDiagram
    SUPPLIERS ||--o{ PURCHASES : delivers
    PURCHASES ||--o{ INGREDIENT_LOTS : contains
    INGREDIENT_LOTS ||--o{ PREP_LOTS : "processed into"
    INGREDIENT_LOTS |o--o{ LOT_USAGES : "drawn from"
    PREP_LOTS |o--o{ LOT_USAGES : "drawn from"
    LOT_USAGES }o--|| BATCHES : "used in"
    RECIPES ||--o{ RECIPE_VARIANTS : versions
    RECIPE_VARIANTS ||--o{ BATCHES : "made from"
    BATCHES ||--o{ PACK_DATES : "packed by"
    RECIPES ||--o{ ORDER_ITEMS : "sold as"
    CONTACTS ||--o{ ORDERS : places
    ORDERS ||--o{ ORDER_ITEMS : contains
    USERS ||--o{ CONTACTS : "rep for"
    USERS ||--o{ WORK_DURATIONS : works
    WORK_DURATIONS ||--o{ BREAKS : has
```

The chain from supplier to packed product is fully connected. Linking packed product to order items, which would
complete the chain from farm to customer, is on the roadmap. It needs a change in how the packing floor records data,
so it's being rolled out in stages.

## Entity-relationship diagrams

Each domain has its own diagram with key columns and notes on why it's shaped that way:

| Domain | Tables |
|---|---|
| [Production](erd/production.md) | recipes, recipe variants and amounts, batches, pack dates, pH readings, adjustments, areas |
| [Ingredient traceability](erd/traceability.md) | suppliers, purchases, ingredient lots, prep lots, lot usages, the ingredient graph |
| [Sales and CRM](erd/sales.md) | contacts, interactions, orders, order items, boxes, the totals view, tags |
| [Time tracking and users](erd/time-tracking-and-users.md) | work durations, breaks, categories, settings, filter presets, dashboard widgets |

Cross-cutting tables are **polymorphic**: comments, taggings, PCQI verifications, and paper_trail `versions`. The
versions table stores `object` and `object_changes` as `jsonb` with `jsonb_path_ops` GIN indexes, so record history can
be searched by field value.

## Integrity in the schema

| Rule | How it's enforced |
|---|---|
| A batch's variant belongs to the batch's recipe | Composite FK `(recipe_variant_id, recipe_id) REFERENCES recipe_variants (id, recipe_id)`, backed by a unique `(id, recipe_id)` index |
| A lot usage draws from exactly one source | `CHECK ((ingredient_lot_id IS NOT NULL AND prep_lot_id IS NULL) OR (ingredient_lot_id IS NULL AND prep_lot_id IS NOT NULL))` |
| Variant names are unique per recipe, ignoring case and spacing | Expression unique index on `(recipe_id, lower(btrim(name)))` |
| One starred filter preset per user per page | Partial unique index `(user_id, page_key) WHERE applied_by_default` |
| A sort direction is only `asc` or `desc` | `CHECK (direction IS NULL OR direction IN ('asc', 'desc'))` |
| One workday per user per date | Unique `(user_id, date)` |
| One ingredient per variant | Unique `(recipe_variant_id, ingredient_id)` |
| Audit history can't be orphaned | `ON DELETE RESTRICT` on lot usages to batches, and on variants to recipes |
| Pack-date quantities are never `NULL` | `NOT NULL DEFAULT 0`, rolled out [without long locks](#zero-downtime-migrations) |
| A derived value can't drift | `net_storage_pails` is a `STORED` generated column |

The composite foreign key is my favorite. A batch keeps `recipe_id` for cheap filtering and grouping, *and*
`recipe_variant_id` for the exact recipe it was made from. That's denormalized, but the database guarantees the two
can never disagree:

```sql
ALTER TABLE batches
  ADD CONSTRAINT fk_batches_variant_recipe
  FOREIGN KEY (recipe_variant_id, recipe_id)
  REFERENCES recipe_variants (id, recipe_id)
  ON DELETE RESTRICT
  NOT VALID;
```

## Indexes that match the queries

- **Composite indexes follow the filters.** Most index pages filter by date and one parent, so there are indexes like
  `batches (recipe_id, date)`, `prep_lots (ingredient_id, date)`, `lot_usages (date, ingredient_lot_id)`,
  `product_counts (recipe_id, unit_type, date)`, and `orders (contact_id, ship_date)`.
- **Sort indexes match `ORDER BY` exactly**, including null ordering: `orders (ship_date DESC NULLS LAST, id DESC)`.
- **Trigram GIN** on `contacts.name` for fuzzy, partial-word search.
- **JSONB GIN** (`jsonb_path_ops`) on paper_trail versions.
- **Replacing redundant indexes.** For example, `pack_dates (batch_id)` was replaced with `(batch_id, recipe_id)`,
  since the leading column still serves batch-only lookups.
- **Query stats over time.** PgHero snapshots `pg_stat_statements` every five minutes and a daily rollup keeps history
  long after the raw rows are pruned ([query performance](../query-performance/README.md#tooling)).

## Zero-downtime migrations

I use [strong_migrations](https://github.com/ankane/strong_migrations), with a 10-second lock timeout so a migration
fails fast instead of queueing behind traffic, and `auto_analyze` after new indexes
([config](migrations/strong_migrations_initializer.rb)). Large changes follow **expand, backfill, validate**:

### 1. Making pack-date quantities `NOT NULL`

[migrations/1-pack-dates-not-null/](migrations/1-pack-dates-not-null)

`ALTER COLUMN ... SET NOT NULL` normally scans the whole table under an `ACCESS EXCLUSIVE` lock, blocking reads and
writes. PostgreSQL skips that scan if a **validated** `CHECK (col IS NOT NULL)` constraint already proves there are no
nulls. Validating a constraint only needs a much weaker lock, so the work splits into steps that never block traffic
for long:

```mermaid
flowchart LR
    m1["Step 1: add STORED generated column net_storage_pails"] --> m2["Step 2: add CHECK col IS NOT NULL as NOT VALID, instant, new writes checked"]
    m2 --> m3["Step 3: backfill NULLs to 0 outside the DDL transaction"]
    m3 --> m4["Step 4: VALIDATE CONSTRAINT with a weak lock, then SET NOT NULL with no scan"]
```

```ruby
# Step 2: enforce on new writes immediately, without scanning existing rows
def up
  COLUMNS.each do |col|
    add_check_constraint :pack_dates, "#{col} IS NOT NULL",
                         name: "pack_dates_#{col}_not_null", validate: false
  end
end
```

```ruby
# Step 3: an anonymous model, so the migration never depends on app code that may change later
disable_ddl_transaction!

def up
  klass = Class.new(ActiveRecord::Base) { self.table_name = "pack_dates" }
  null_predicate = COLUMNS.map { |c| "#{c} IS NULL" }.join(" OR ")
  set_clause = COLUMNS.map { |c| "#{c} = COALESCE(#{c}, 0)" }.join(", ")

  # few enough rows we don't need to batch it, do it all at once
  klass.unscoped.where(null_predicate).update_all(set_clause)
end
```

```ruby
# Step 4: validating takes a weak lock; SET NOT NULL then trusts the validated constraint
def up
  COLUMNS.each do |col|
    validate_check_constraint :pack_dates, name: "pack_dates_#{col}_not_null"
    change_column_null :pack_dates, col, false
  end
end
```

The generated column (step 1) means "net pails stored" is computed once on write and can be read, summed, and charted
like any column, instead of repeating `pails_stored - pails_unstored - pails_discarded` in every query:

```ruby
add_column :pack_dates, :net_storage_pails, :virtual,
           type: :float,
           as: "pails_stored - pails_unstored - pails_discarded",
           stored: true
```

### 2. Introducing recipe variants with a composite foreign key

[migrations/2-recipe-variants-composite-fk/](migrations/2-recipe-variants-composite-fk)

1. Create `recipe_variants`, with the expression unique index and the `(id, recipe_id)` index the composite FK needs.
2. Generate a default variant per recipe in one `INSERT ... SELECT`, locking it if batches already use it. Backfill
   `recipe_amounts` and `batches` with `UPDATE ... FROM`. Then add both foreign keys and the `NOT NULL` checks as
   `NOT VALID`.
3. Validate the checks, `SET NOT NULL`, **drop the now-redundant checks**, and validate both foreign keys.

### 3. Adding a foreign key to a live table

[migrations/3-lot-usages-batch-fk/](migrations/3-lot-usages-batch-fk)

Add the reference with an index built `CONCURRENTLY`, add the foreign key `NOT VALID`, then validate it in its own
migration, so each step only holds short or non-blocking locks.

## SQL view: order recipe totals

[views/order_recipe_totals_v01.sql](views/order_recipe_totals_v01.sql), managed with
[Scenic](https://github.com/scenic-views/scenic)

Pick sheets, order pages, and the API all need per-order, per-recipe totals by unit size, plus "case equivalents"
(converting jars and bulk gallons into cases). The view computes everything in one pass with `FILTER` aggregates:

```sql
SELECT
  order_items.order_id,
  order_items.recipe_id,
  COALESCE(SUM(order_items.quantity) FILTER (WHERE order_items.size = 0), 0) AS cases,
  COALESCE(SUM(order_items.quantity) FILTER (WHERE order_items.size = 4), 0) AS jars,
  -- ... bulk sizes ...
  COALESCE(SUM(
    order_items.quantity * CASE order_items.size
      WHEN 0 THEN 1
      WHEN 4 THEN 1.0 / 12
      WHEN 1 THEN COALESCE(recipes.jars_per_gallon, 8) / 12
      WHEN 3 THEN COALESCE(recipes.jars_per_gallon, 8) * 5 / 12
    END
  ), 0) AS case_equivalents,
  BOOL_OR(order_items.size IN (1, 3)) AS has_bulk_items
FROM order_items
INNER JOIN recipes ON recipes.id = order_items.recipe_id
GROUP BY order_items.order_id, order_items.recipe_id
```

It's exposed as a read-only model with a composite primary key, so it works with normal associations and preloading:

```ruby
# Backed by the order_recipe_totals database view (db/views/order_recipe_totals_v*.sql).
class OrderRecipeTotal < ApplicationRecord
  self.primary_key = %i[order_id recipe_id]

  belongs_to :order
  belongs_to :recipe

  filter_with :from_date, ->(date) { joins(:order).where(orders: { ship_date: date.. }) }
  filter_with :to_date, ->(date) { joins(:order).where(orders: { ship_date: ..date }) }
  scope :with_bulk_items, -> { where(has_bulk_items: true) }

  def readonly? = true
end

class Order < ApplicationRecord
  has_many :recipe_totals, class_name: 'OrderRecipeTotal'

  # reads the preloaded rows instead of querying per recipe
  def case_equivalents_for(recipe)
    recipe_totals.find { |total| total.recipe_id == recipe.id }&.case_equivalents || 0
  end
end

class OrdersController < ApplicationController
  set_included_associations_index_page [:contact, :recipe_totals, { order_items: :recipe }, { taggings: :tag }]
end
```

The view's header comment notes that the size values mirror an enum, and that **changing the enum requires a new
view version**. Scenic versions views like migrations, so that change is reviewable too.
