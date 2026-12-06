# Query performance

[Back to overview](../README.md)

Piccolo's index pages show **derived values** for every row, such as barrels remaining, storage pails remaining, pH
readings still needed, or total break time, and they total those values across the whole filtered set. Done naively,
each derived value is a query per row, or a load of every child record into Ruby. These are the techniques I use to
keep pages at a handful of queries no matter how many rows they show.

- [Aggregate-loading scopes](#aggregate-loading-scopes)
- [Declarative eager loading per controller](#declarative-eager-loading-per-controller)
- [Scoped preloading](#scoped-preloading)
- [Parallel queries with load_async](#parallel-queries-with-load_async)
- [Generated columns and views](#generated-columns-and-views)
- [Tooling](#tooling)
- [Next: database functions and triggers](#next-database-functions-and-triggers)

## Aggregate-loading scopes

Each derived value is written **once** as a SQL fragment. A scope selects it as an extra column with a correlated
subquery, so it arrives in the same round trip as the rows. The same fragment drives sorting and filtering, so the
number in the table, the sort order, and the filter can never disagree.

```ruby
class Batch < ApplicationRecord
  def self.sum_pack_dates_sql(column, same_recipe: false, recipe_ids: nil, byproducts_only: false)
    recipe_filter = # ... optional filter: same recipe, byproducts only, or specific recipe ids ...

    <<~SQL.squish
      COALESCE((
        SELECT SUM(pack_dates.#{column})
        FROM pack_dates
        WHERE pack_dates.batch_id = batches.id
        #{recipe_filter}
      ), 0)
    SQL
  end

  def self.barrels_remaining_sql(precision: 2, name: nil)
    <<~SQL.squish
      ROUND((
        batches.barrels_started
        - #{sum_pack_dates_sql(:barrels_emptied, same_recipe: true)}
        - #{sum_pack_dates_sql(:barrels_discarded)}
        + #{sum_batch_adjustments_sql(:barrels_adjusted)}
      )::numeric, #{precision}) #{name.presence || ""}
    SQL
  end

  # load it as a column...
  scope :with_barrels_remaining_values, lambda {
    select("batches.*", barrels_remaining_sql(name: 'barrels_remaining'))
  }

  # ...sort by it (wrapped in Arel so .reverse_order and .last still work)...
  sort_by :barrels_remaining, ->(direction = 'desc') { order(directed_arel(barrels_remaining_sql, direction)) }

  # ...and filter by it
  scope :with_pails_remaining, -> { where("#{pails_remaining_sql} > 0") }
end
```

The getter uses the preloaded column when it's there, and falls back to a single-row query otherwise, so callers
never need to know how the record was loaded:

```ruby
def barrels_remaining
  return self[:barrels_remaining] if has_attribute?(:barrels_remaining)

  self.class.where(id: id).pick(Arel.sql(self.class.barrels_remaining_sql)) || 0
end
```

The batches index stacks four of these on one query:

```ruby
@records = @records.includes(included_associations_index_page)
                   .with_storage_pails_remaining_values
                   .with_byproduct_storage_pails_remaining_values
                   .with_barrels_remaining_values
                   .with_phs_remaining_values
```

The same pattern appears in other forms where they fit better:

- **`GROUP BY` aggregates** for recipe totals across all batches:

  ```ruby
  scope :with_barrels_started_values, -> {
    left_joins(:batches)
      .group(:id)
      .select("recipes.*", "COALESCE(SUM(batches.barrels_started), 0) AS barrels_started")
  }
  ```

- **Arel instead of SQL strings** for prep lot usage:

  ```ruby
  scope :with_quantity_used, -> {
    select(
      arel_table[Arel.star],
      LotUsage.where(prep_lot_id: arel_table[:id])
              .select(LotUsage.arel_table[:quantity].sum.coalesce(0))
              .arel.as('quantity_used')
    )
  }
  ```

- **Time-aware SQL** for break totals. A break that is still in progress counts up to *now*, in the business's time
  zone, because break times are wall-clock values:

  ```ruby
  TOTAL_BREAK_DURATION_SQL = <<~SQL.squish.freeze
    COALESCE(SUM(
      CASE
        WHEN breaks.end_time IS NULL
          THEN EXTRACT(EPOCH FROM ((NOW() AT TIME ZONE '#{Time.zone.tzinfo.name}')::time - breaks.start_time::time))
        ELSE breaks.duration_seconds
      END
    ), 0)::int
  SQL

  scope :with_total_break_duration, lambda {
    select('work_durations.*', <<-SQL)
      (SELECT #{TOTAL_BREAK_DURATION_SQL} FROM breaks WHERE breaks.work_duration_id = work_durations.id)
      AS total_break_duration_seconds
    SQL
  }
  ```

  It's also exposed as a scoped association (`has_many :work_durations_with_total_break_duration`), so it can be
  preloaded through users.

- **Server-side CSV export** of batches runs as one query over pre-aggregated derived tables, filtered with
  `WHERE batches.id = ANY($1)`, instead of instantiating models.

## Declarative eager loading per controller

Every controller declares what its index and show pages render, and the shared indexing concern applies it.

```ruby
class BatchesController < ApplicationController
  set_default_sorter :by_date
  set_included_associations_index_page [:pack_dates, :phs, :recipe_variant, { verification: :user }, { recipe: :byproducts }]
  set_included_associations_show_page [:phs, :areas, :lot_usages, pack_dates: :recipe, recipe_variant: { recipe_amounts: :ingredient }]
end
```

The subtle part is that index pages label records (and their associations) by calling `#to_s`, and `#to_s` often
reads an association, such as a batch's recipe code. So each **model** declares what its `#to_s` needs, and the
controller merges that in at request time. That way a new `#to_s` that reads an association can't quietly add an
N+1 to every page that lists that model:

```ruby
# ApplicationRecord
# Associations #to_s reads, so lists that label many records at once (e.g. version history) can preload them
class_attribute :to_s_includes, instance_writer: false, default: []

# Batch
self.to_s_includes = [:recipe]
# Ph (nested through its batch)
self.to_s_includes = [{ batch: Batch.to_s_includes }]

# FilteredIndexing
# The associations set for the index page plus whatever the model's #to_s reads, since index pages label records with it.
# Read at request time so controllers that never call set_included_associations_index_page still get them.
def included_associations_index_page
  model = begin
    model_class
  rescue NameError # e.g. the bare ApplicationController that for_controller falls back to
    nil
  end
  index_page_associations | (model.try(:to_s_includes) || [])
end
```

These are stored as frozen `class_attribute`s, so they can only be set at the class level and never mutated
per request. `includes` then picks `preload` or `eager_load` depending on whether the filters reference the
association. Nested "has many" tables on show pages reuse the *child* controller's declaration through
`ApplicationController.for_controller(model)`, so a batch's pack-dates tab preloads exactly what the pack-dates index
would.

**Paginating without losing totals.** Tables total their columns across the whole filtered set, not just the current
page. The controller keeps two relations: a paginated one with the full includes for rendering, and an unpaginated
one for aggregations, which drops the display-only includes and keeps only what the totals read.

## Scoped preloading

The supervisor hours view shows many users, each with their work durations for a pay period. Instead of an N+1 or
an unbounded `includes`, it preloads **only the date range in view**, with a custom scope:

```ruby
ActiveRecord::Associations::Preloader.new(
  records: @users,
  associations: :work_durations,
  scope: work_durations_preload_scope
).call
```

## Parallel queries with load_async

The production timeline (the home page) loads six independent, date-ranged collections. With `load_async`, they run
in parallel on background threads while the controller keeps going, and the page waits only for the slowest query
instead of the sum of all six:

```ruby
@batches    = Batch.with_from_date(@start_date).with_to_date(@end_date).includes(:recipe).load_async
@pack_dates = PackDate.with_from_date(@start_date).with_to_date(@end_date).includes(:recipe).load_async
@purchases  = Purchase.with_from_date(@start_date).with_to_date(@end_date).includes(:supplier, ingredient_lots: :ingredient).load_async
@prep_lots  = PrepLot.with_from_date(@start_date).with_to_date(@end_date).includes(:ingredient, ingredient_lot: :ingredient).load_async
@lot_usages = LotUsage.with_from_date(@start_date).with_to_date(@end_date).includes(prep_lot: :ingredient, ingredient_lot: :ingredient).load_async
@orders     = Order.with_from_date(@start_date).with_to_date(@end_date).includes(order_items: :recipe).load_async
```

Async queries need their own connections, so the pool is sized for them explicitly:

```ruby
# config/application.rb
config.active_record.async_query_executor = :global_thread_pool
config.active_record.global_executor_concurrency = ENV.fetch("ASYNC_QUERY_CONCURRENCY") { 2 }.to_i
```

```yaml
# config/database.yml: one connection per Puma/Sidekiq thread, plus the load_async background threads
pool: <%= ENV.fetch("RAILS_MAX_THREADS") { 5 }.to_i + ENV.fetch("ASYNC_QUERY_CONCURRENCY") { 2 }.to_i %>
```

## Generated columns and views

- **Stored generated column.** `pack_dates.net_storage_pails` is
  `pails_stored - pails_unstored - pails_discarded`, computed by PostgreSQL on write. The pails-remaining subqueries
  sum one column instead of three, the chart widgets can plot it directly, and the formula can't drift between
  call sites. The audit log (paper_trail) skips it, since it isn't user-editable.
  [Migration](../database/migrations/1-pack-dates-not-null/20260724170107_add_generated_column_to_pack_dates.rb).
- **SQL view.** `order_recipe_totals` computes per-order, per-recipe totals by size and case equivalents with `FILTER`
  aggregates. It's preloaded as an association (`has_many :recipe_totals`) and read in memory, so the pick sheet and
  order index don't run per-order sums. [Details](../database/README.md#sql-view-order-recipe-totals).

## Tooling

You can't improve what you don't measure, so the app tracks query performance in every environment:

- **Prosopite** (development and test) groups structurally identical queries fired from the same line of code, which
  is what an N+1 actually looks like. It fingerprints queries by parse tree with `pg_query`, so bind values and comment
  tags don't break the grouping. It reports at two repeats, with a short allow-list.
- **Query log tags** annotate every statement with `/*application,controller,action,job*/`, so PgHero,
  rack-mini-profiler, and rails_performance show which endpoint or job issued each query. The tags are kept
  low-cardinality (no request ids), because each distinct comment is a distinct prepared statement.
- **PgHero, with history.** `pg_stat_statements` only reports totals since the last reset. A job snapshots it every
  five minutes, rolls each day up into a permanent table with an idempotent upsert, and prunes raw snapshots after
  90 days:

  ```sql
  INSERT INTO pghero_query_stats_daily (database, "user", query_hash, query, date, total_time, calls)
  SELECT database, COALESCE("user", ''), query_hash, MAX(query), captured_at::date,
         SUM(total_time), SUM(calls)
  FROM pghero_query_stats
  WHERE captured_at >= ((now() AT TIME ZONE 'UTC')::date - 1) AND query_hash IS NOT NULL
  GROUP BY database, COALESCE("user", ''), query_hash, captured_at::date
  ON CONFLICT (database, query_hash, "user", date)
  DO UPDATE SET total_time = EXCLUDED.total_time,
                calls = EXCLUDED.calls,
                query = EXCLUDED.query
  ```

  It recomputes yesterday and today on every run, so a day is complete once it has passed and a missed run never
  leaves a gap.
- **rails_performance** tracks slow requests (over 500 ms) on a separate Redis database, behind an admin check.

## Next: database functions and triggers

*In progress.* Some derived values are **stored** rather than computed on read, because they're read far more often
than they change: an ingredient lot's and prep lot's `current_quantity` (pounds remaining), and each ingredient's
estimated pounds in stock. Today, model callbacks keep them current. For example, saving a lot usage recalculates the
lots it draws from.

That works, but only for writes that go through those callbacks. Bulk `update_all` calls, data migrations, and console
fixes can skip them. The plan is to move these recalculations into **PL/pgSQL functions called by triggers** on the
tables that change the values (`lot_usages`, `prep_lots`, `ingredient_lots`):

- `AFTER INSERT OR UPDATE OR DELETE` triggers recalculate only the affected parent rows, using `OLD` and `NEW`, so
  moving a usage from one lot to another updates both lots.
- Functions and triggers live in versioned migrations, reviewed like any schema change.
- The existing model tests become the regression suite: the stored value has to match a full recompute after every
  kind of write, including bulk updates.

I'll add the write-up and code here once it ships.
