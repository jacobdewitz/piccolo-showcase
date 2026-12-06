# ERD: Production

[Back to database design](../README.md)

Recipes are made in batches. Each batch is made from one **recipe variant** (a specific set of ingredient amounts),
which gets locked once a batch uses it, so historical batches always point at the exact recipe they were made with.
A batch's barrels are then consumed by **pack dates** (packed into cases and bulk, or re-stored as storage pails),
adjusted by **batch adjustments** (spoilage, miscounts), and checked with per-barrel **pH readings**.

```mermaid
erDiagram
    RECIPES ||--o{ RECIPE_VARIANTS : "has versions"
    RECIPES ||--o{ RECIPES : "byproduct of"
    RECIPE_VARIANTS ||--o{ RECIPE_AMOUNTS : "lists"
    INGREDIENTS ||--o{ RECIPE_AMOUNTS : "used in"
    RECIPES ||--o{ BATCHES : "made as"
    RECIPE_VARIANTS ||--o{ BATCHES : "made from"
    BATCHES ||--o{ PACK_DATES : "packed by"
    RECIPES ||--o{ PACK_DATES : "packed as"
    BATCHES ||--o{ BATCH_ADJUSTMENTS : "adjusted by"
    BATCHES ||--o{ PHS : "measured by"
    BATCHES }o--o{ AREAS : "stored in"
    RECIPES ||--o{ PRODUCT_COUNTS : "counted as"

    RECIPES {
        bigint id PK
        string code UK
        string name UK
        bigint byproduct_of_id FK "self reference, e.g. kvass from beets"
        float pails_per_barrel
        float jars_per_gallon
        int default_shelf_months
        boolean archived
    }
    RECIPE_VARIANTS {
        bigint id PK
        bigint recipe_id FK "ON DELETE RESTRICT"
        string name "unique per recipe on lower(btrim(name))"
        datetime locked_at "set once a batch uses it"
        boolean active
    }
    RECIPE_AMOUNTS {
        bigint id PK
        bigint recipe_variant_id FK "unique with ingredient_id"
        bigint ingredient_id FK
        float pounds_per_barrel
        boolean optional
    }
    BATCHES {
        bigint id PK
        bigint recipe_id FK
        bigint recipe_variant_id FK "composite FK with recipe_id"
        date date
        int harvest_year
        float barrels_started
        boolean ready_to_pack
    }
    PACK_DATES {
        bigint id PK
        bigint batch_id FK
        bigint recipe_id FK "differs from batch when packing a byproduct"
        date date
        float barrels_emptied "NOT NULL DEFAULT 0"
        int cases_packed "NOT NULL DEFAULT 0"
        float pails_stored "NOT NULL DEFAULT 0"
        float pails_unstored "NOT NULL DEFAULT 0"
        float pails_discarded "NOT NULL DEFAULT 0"
        float net_storage_pails "STORED generated column"
    }
    BATCH_ADJUSTMENTS {
        bigint id PK
        bigint batch_id FK
        bigint recipe_id FK
        int barrels_adjusted
        float cases_adjusted
        int reason "enum"
    }
    PHS {
        bigint id PK
        bigint batch_id FK
        bigint user_id FK
        float value
        date date
    }
    AREAS {
        bigint id PK
        string name UK
    }
    INGREDIENTS {
        bigint id PK
        string name UK
    }
    PRODUCT_COUNTS {
        bigint id PK
        bigint recipe_id FK
        int unit_type "enum"
        date date "indexed with recipe_id and unit_type"
        float quantity
    }
```

## Why it's shaped this way

- **Variants are immutable once used.** Without variants, editing a recipe's ingredient amounts would change the
  recorded recipe of every past batch. Now a tweak means a new variant. Saving a batch sets the variant's `locked_at`,
  and after that its ingredient amounts can't be added, changed, or removed, and the variant can't be deleted.
- **A composite foreign key keeps two columns consistent.** A batch stores both `recipe_id` (for fast filtering and
  grouping) and `recipe_variant_id`. `FOREIGN KEY (recipe_variant_id, recipe_id) REFERENCES recipe_variants (id, recipe_id)`
  makes it impossible for a batch to point at another recipe's variant. It's backed by a unique `(id, recipe_id)`
  index on `recipe_variants`.
- **Pack dates carry their own `recipe_id`.** Byproducts (such as kvass from a beet batch) are packed from the parent
  batch, so the packed recipe can differ from the batch's recipe. The composite `(batch_id, recipe_id)` index serves
  the "remaining by recipe" subqueries.
- **Quantities are `NOT NULL DEFAULT 0`.** These columns feed `SUM()` arithmetic everywhere, and a single `NULL` turns a
  whole expression `NULL`. See the [four-step migration](../README.md#zero-downtime-migrations) that enforced this.
