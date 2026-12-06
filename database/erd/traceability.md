# ERD: Ingredient traceability

[Back to database design](../README.md)

Food-safety audits require tracing any finished batch back to the farm and purchase its ingredients came from, and
forward from a purchase to every batch it ended up in. This part of the schema is that chain:

```
Supplier -> Purchase -> Ingredient Lot -> (optionally) Prep Lot -> Lot Usage -> Batch
```

Example: 5 lbs of ginger (ingredient lot) is processed into 3 lbs of pureed ginger (prep lot), and 3 lbs of that is
used (lot usage) in a batch of kimchi.

```mermaid
erDiagram
    SUPPLIERS ||--o{ PURCHASES : "delivers"
    PURCHASES ||--o{ INGREDIENT_LOTS : "contains"
    INGREDIENTS ||--o{ INGREDIENT_LOTS : "lot of"
    INGREDIENT_LOTS ||--o{ PREP_LOTS : "processed into"
    INGREDIENTS ||--o{ PREP_LOTS : "lot of"
    INGREDIENT_LOTS |o--o{ LOT_USAGES : "drawn from"
    PREP_LOTS |o--o{ LOT_USAGES : "drawn from"
    BATCHES ||--o{ LOT_USAGES : "consumes"
    INGREDIENTS ||--o{ INGREDIENT_LINKS : "source"
    INGREDIENTS ||--o{ INGREDIENT_LINKS : "target"
    INGREDIENTS ||--|| INGREDIENT_TOTALS : "summarized by"

    SUPPLIERS {
        bigint id PK
        string name UK
        int code UK
    }
    PURCHASES {
        bigint id PK
        bigint supplier_id FK
        date date
        int harvest_year
        string lot_number UK
    }
    INGREDIENTS {
        bigint id PK
        string name UK
        boolean preppable
        boolean processable
        boolean archived "indexed"
    }
    INGREDIENT_LINKS {
        bigint id PK
        bigint source_id FK "unique with target_id"
        bigint target_id FK
        string process "e.g. pureed"
    }
    INGREDIENT_LOTS {
        bigint id PK
        bigint purchase_id FK
        bigint ingredient_id FK
        float quantity "pounds received"
        int cost "cents"
        string extended_lot_number
        decimal current_quantity
    }
    PREP_LOTS {
        bigint id PK
        bigint ingredient_id FK "the prepped ingredient"
        bigint input_ingredient_lot_id FK "the raw lot consumed"
        date date
        decimal raw_ingredient_poundage
        decimal waste
        decimal current_quantity
    }
    LOT_USAGES {
        bigint id PK
        bigint ingredient_lot_id FK "exactly one of these two"
        bigint prep_lot_id FK "exactly one of these two"
        bigint batch_id FK "ON DELETE RESTRICT"
        date date "indexed with each lot id"
        float quantity
        float lbs_brought_in
        float lbs_brought_out
        boolean lot_done
        int rating "quality tier"
    }
    BATCHES {
        bigint id PK
        bigint recipe_id FK
        date date
    }
    INGREDIENT_TOTALS {
        bigint id PK
        bigint ingredient_id FK
        decimal total_pounds_created
        decimal estimated_pounds_in_stock
    }
```

## Why it's shaped this way

- **A lot usage draws from exactly one source.** It can consume a raw ingredient lot *or* a prepped lot, never both
  and never neither. Rather than a polymorphic pair (which can't have real foreign keys), there are two nullable FK
  columns and a check constraint:

  ```sql
  CHECK ((ingredient_lot_id IS NOT NULL AND prep_lot_id IS NULL)
      OR (ingredient_lot_id IS NULL AND prep_lot_id IS NOT NULL))
  ```

  Both sides keep referential integrity, and the "exactly one" rule holds no matter which code path writes the row.
- **Ingredients form a graph.** `ingredient_links` (source to target) records which raw ingredients can become which
  prepped ones, such as ginger to pureed ginger. Forms only offer lots that can actually make the chosen prep lot.
- **`ON DELETE RESTRICT` on lot usages to batches.** Deleting a batch that has recorded ingredient usage would break
  the audit trail, so the database refuses. That foreign key was added to a live table in
  [three migrations](../migrations/3-lot-usages-batch-fk): index concurrently, add the FK as `NOT VALID`, then validate.
- **`(date, lot_id)` composite indexes** serve the mass-balance report, which sums usage per lot over a date range.
- **Remaining quantities** are currently maintained by the application. Moving that into database functions and
  triggers is on the [roadmap](../../query-performance/README.md#next-database-functions-and-triggers).
