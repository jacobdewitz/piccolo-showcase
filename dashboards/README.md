# Dashboards

[Back to overview](../README.md)

The analytics dashboard gives each user a grid of up to 12 widgets that they can add, remove, and reorder. Charts
include production per week, barrels by recipe, orders by customer type, and case-equivalent sales per recipe. Lists
include upcoming sales calls, UPS orders missing from ShipStation, and customers with outstanding QuickBooks balances.
Each graph has range buttons (week, month, quarter, year) that redraw it in place.

The challenge was making widgets **configurable by users** (and stored as JSON) without ever letting a request choose
a table, column, or SQL fragment. I built the system in `app/models/dashboards/` as plain Ruby objects.

- [Design](#design)
- [The catalog is the allowlist](#the-catalog-is-the-allowlist)
- [Series and widgets](#series-and-widgets)
- [One builder for every path](#one-builder-for-every-path)
- [Persistence and ordering](#persistence-and-ordering)
- [Code](#code)

## Design

```mermaid
flowchart LR
    subgraph sources [Where definitions come from]
        cat["Catalog::WIDGETS preset"]
        saved["DashboardWidget.config (jsonb)"]
        params["Graph data API params"]
    end

    builder["WidgetBuilder"]
    catalog["Catalog::MODELS allowlist"]

    subgraph data [Data side]
        agg["Series::Aggregate: counts and sums, groupdate buckets"]
        rec["Series::Records: sorted, limited lists"]
    end

    subgraph presentation [Presentation side]
        graphWidget["Widget::Graph: requires chart_data, to_params, with"]
        listWidget["Widget::List: requires records"]
    end

    cat --> builder
    saved --> builder
    params --> builder
    builder --> agg
    builder --> rec
    agg -.->|validate| catalog
    rec -.->|validate| catalog
    agg --> graphWidget
    rec --> listWidget
    graphWidget --> chartkick["chartkick + Chart.js"]
```

Widgets are split into two independent halves:

- A **series** (the data side) knows which model to read, the date range, filters, grouping, and aggregation. It
  validates itself against the catalog and knows nothing about how it's displayed.
- A **widget** (the presentation side) knows its title, size, and chart type, and declares which series methods it
  `requires`. Any series that answers those methods can back it.

## The catalog is the allowlist

[`Catalog`](code/catalog.rb) lists every model a widget may query, and for each one, the closed set of groupings,
aggregations, filter scopes, and sort scopes it allows:

```ruby
# MODELS doubles as the security allowlist for Api::GraphDataController and for saved
# DashboardWidget configs: the params that travel over the wire are catalog keys, never
# table, column, or scope names the catalog hasn't listed.
MODELS = {
  'Batch' => {
    date_attribute: :date,
    groupings: %i[recipe_code],
    aggregations: { barrel_count: [:sum, :barrels_started] }
  },
  'OrderItem' => {
    # date is held on the parent Order record
    date_attribute: 'orders.ship_date',
    date_join: :order,
    groupings: %i[recipe_code],
  },
  'Contact' => {
    filters: %i[next_call_scheduled next_call_within_month in_quickbooks owes_quickbooks_balance],
    sorts: %i[by_next_call by_order_count by_last_interaction by_quickbooks_balance]
  },
  # ...
}.freeze
```

A grouping is a key like `:recipe_code` that maps to `{ joins: :recipe, column: 'recipes.code' }` on the server.
Clients send only `recipe_code`, never `recipes.code`. Enum groupings carry a label lookup, so a pie chart says
"Distributor" instead of `2`.

Every series validates on construction, so **there's no path that skips validation**:

```ruby
def validate!
  raise InvalidWidget, "unknown model #{@model_name.inspect}" if model_settings.nil?
  raise InvalidWidget, "unknown range #{@range.inspect}" if @range && !RANGES.key?(@range)
  raise InvalidWidget, "#{@model_name} has no date to filter by" if dated? && date_attribute.nil?

  unknown = @filters - model_settings.fetch(:filters, [])
  return if unknown.empty?

  raise InvalidWidget, "#{@model_name} cannot be filtered by #{unknown.map(&:inspect).join(', ')}"
end
```

Subclasses extend it. `Aggregate` checks the date grouping against the five groupdate methods, the aggregation
against the model's catalog entry, and the grouping. `Records` checks the sort scope, the direction (`asc` or
`desc` only), and that each `includes` is a real association, and it clamps `limit` to 1 through 50. Only after
validation does anything reach `public_send`.

The graph data endpoint is therefore tiny:

```ruby
class Api::GraphDataController < ApiController
  def show
    render json: Dashboards::WidgetBuilder.from_params(params).chart_data
  rescue Dashboards::InvalidWidget => e
    render json: { errors: [e.message] }, status: :unprocessable_entity
  end
end
```

Tests post unknown models, groupings, and filters to it and assert a 422.

## Series and widgets

[`Series::Aggregate`](code/series/aggregate.rb) builds a grouped, date-bucketed relation with
[groupdate](https://github.com/ankane/groupdate) and shapes the result for chartkick. A grouped time series comes back
from ActiveRecord keyed by `[group, bucket]` pairs, which chartkick.js won't split into separate lines, so it's
regrouped into `[{ name:, data: }]`:

```ruby
def chart_data
  if grouped? && time_series?   # e.g. a stacked bar graph
    multi_series
  elsif grouped?                # e.g. a pie chart
    counts.transform_keys { |name| label_for(name) }
  else
    counts                      # a regular time series
  end
end

# counts is keyed by [group, bucket]; regroup into one series per group.
def multi_series
  counts.group_by { |(name, _bucket), _value| name }
        .map { |name, rows| { name: label_for(name), data: rows.to_h { |(_, bucket), value| [bucket, value] } } }
end
```

Widgets declare their contract with the series, and it's checked when the widget is built, not when it renders:

```ruby
class Graph < Base
  self.default_series_type = :aggregate
  requires :chart_data, :to_params, :with
end

class List < Base
  self.default_series_type = :records
  requires :records
end
```

Graphs render their data server-side, so the page paints without a second request. The range buttons then call
`/api/graph_data` with `series.with(range: :year).to_params`, and a Stimulus controller swaps the data into the
existing chart with `updateData`. A series round-trips through `to_h`, `to_params`, and `with`, so "the same chart over
a different range" is one immutable copy.

## One builder for every path

[`WidgetBuilder`](code/widget_builder.rb) is the only place widgets are constructed, whether the definition is a
catalog preset, a saved config, a preset with overrides, or an inline one-off:

```ruby
WidgetBuilder.build(:batches_per_week)                    # catalog entry
WidgetBuilder.build(:batches_per_week, range: :year)      # catalog entry + series shorthand override
WidgetBuilder.build(chart_type: :pie_chart,               # inline one-off
                    series: { model: 'Order', group_by: :contact_kind })
```

It deep-merges overrides over the preset, normalizes `jsonb` string keys, and expands top-level shorthand
(`range: :year` means `series: { range: :year }`). It also rejects shorthand that would be ambiguous with more than
one series. Unknown option keys raise instead of being silently ignored.

## Persistence and ordering

- [`DashboardWidget`](code/dashboard_widget.rb) stores a `catalog_key` plus a `config` jsonb that holds exactly what
  `WidgetBuilder` accepts. Its validation builds the widget, so an invalid config can never be saved. If the catalog
  later changes underneath a saved row, that widget is skipped with a log line instead of breaking the page.
- New users see a starter set defined in code. The first edit **materializes** it into rows, which is what gives
  "remove" and "move" something to act on.
- Positions are unique per user and dashboard (`UNIQUE (user_id, dashboard_key, position)`). Swapping neighbors runs
  in a transaction and parks one widget at position 0 first, since the index is checked per row:

  ```ruby
  def swap_positions(widget, neighbour)
    DashboardWidget.transaction do
      from = widget.position
      to = neighbour.position

      widget.update_column(:position, 0)
      neighbour.update_column(:position, from)
      widget.update_column(:position, to)
    end
  end
  ```

## Code

| File | What to look at |
|---|---|
| [code/catalog.rb](code/catalog.rb) | The allowlist and the widget presets |
| [code/series/base.rb](code/series/base.rb) | Validation, date ranges, `to_params`, `with` |
| [code/series/aggregate.rb](code/series/aggregate.rb) | groupdate buckets, chartkick shaping |
| [code/series/records.rb](code/series/records.rb) | Sorted, limited, preloaded lists |
| [code/widget/base.rb](code/widget/base.rb) | The `requires` contract |
| [code/widget/graph.rb](code/widget/graph.rb), [code/widget/list.rb](code/widget/list.rb) | Widget types |
| [code/widget_builder.rb](code/widget_builder.rb) | The factory |
| [code/dashboard_widget.rb](code/dashboard_widget.rb) | Persistence, starter widgets |
| [code/graph_data_controller.rb](code/graph_data_controller.rb) | The JSON endpoint |
