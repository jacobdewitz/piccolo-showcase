# Presenter DSL

[Back to overview](../README.md)

Piccolo has about 45 kinds of records, and nearly all of them need the same set of pages: a filterable, sortable
index table with totals and CSV export; a show page with a summary and lazy-loaded tabs of related records; forms; and
cells that can be edited in place. Building each page by hand would mean about 45 slightly different copies of the
same views.

Instead, each model has a **presenter**: a small declarative class that says *what* to show. A generic controller and
a set of shared partials decide *how*. The original presenter core (sections, fields, filters, and form inputs)
predates me. I extended it with **flags, aggregations, custom display rows, history tabs, and the whole inline-editing
pipeline**, and moved most pages onto it.

- [What a presenter looks like](#what-a-presenter-looks-like)
- [The building blocks](#the-building-blocks)
- [How a page renders](#how-a-page-renders)
- [Inline editing over Turbo Streams](#inline-editing-over-turbo-streams)
- [Trade-offs](#trade-offs)
- [Code](#code)

## What a presenter looks like

```ruby
class BatchPresenter < ApplicationPresenter
  self.resource_icon = "🛢"
  self.csv_link = true
  self.commentable = true
  self.name_alias = 'Starting'
  self.sorters = %i[by_date by_barrels_remaining by_storage_pails_remaining by_byproduct_storage_pails by_recipe]

  filter_input :with_recipe, :dropdown, collection: ->(_batch) { Recipe.alphabetical }, label_attribute: :code, value_attribute: :code
  filter_input :with_from_date, :date
  filter_input :with_to_date, :date
  extra_filter_input :with_verified, :dropdown          # collapsed by default
  extra_filter_input :with_tag, :text, placeholder: "tag, value, or both"

  input_field :date, html5: true
  input_field :barrels_started
  association_field :recipe_variant, collection: ->(_) { RecipeVariant.for_display.active.non_byproduct.alphabetical }
  association_field :areas, as: :check_boxes

  section :table do |table|
    table.field :to_s, :show_link, label: "Batch"
    table.field :barrels_started, :quantity
    table.field :barrels_remaining, :quantity
    table.field :storage_pails_remaining, :quantity
    table.field :phs_remaining, :quantity
    table.field :verification, :verification
    table.field :ready_to_pack, :check_mark, hide_x: true

    table.aggregation :barrels_started, source: :barrels_started, precision: 1
    table.aggregation :barrels_remaining, ->(batches) { batches.sum(&:barrels_remaining) }
    table.aggregation :storage_pails_remaining, ->(batches) { batches.sum(&:storage_pails_remaining) }
  end

  # ... summary and tab sections ...
end
```

A section can be a table, a summary, or a tab (any section whose name ends in `tab`), and one presenter can have
several. The time-tracking presenter, for example, has an employee-facing `:table` and a `:supervisor_hours_view`
with different editable fields, both rendered by the same partials:

```ruby
section :table do |table|
  table.field :start_time_string, :bound_time_field, label: 'Clock In', attribute_name: :start_time_string
  table.field :end_time_string, :bound_time_field, label: 'Clock Out', attribute_name: :end_time_string
  table.field :total_break_duration_minutes, :bound_number_field, label: 'Total Break Time', attribute_name: :total_break_duration, min_value: 0
  table.field :user_confirmed, :bound_checkbox, label: 'Confirmed?', hint: 'Check to confirm hours for payroll'

  table.aggregation :total_hours, source: :net_duration_seconds, divisor: 3600.0, precision: 2

  table.flag :auto_clocked_out, ->(wd) { wd.auto_clocked_out? }, priority: 2
  table.flag :is_weekend, ->(wd) { [0, 6].include? wd&.date&.wday }, color: 'gray', priority: 1
  table.flag :is_approved, ->(wd) { wd.supervisor_approved }, cell_options: { disabled: true }
end

section :supervisor_hours_view do |table|
  table.field :supervisor_approved, :bound_checkbox, label: 'Approved?',
              additional_params: { presenter_section: 'supervisor_hours_view' }

  # inserts an "approve this week" button row after each pay week
  table.custom_display_option :approve_entire_week,
                              proc { |wd, _, options| split_point? wd, options[:prev_record] },
                              partial: 'approval_button',
                              add_after_last_record: true
end
```

## The building blocks

| DSL | What it does |
|---|---|
| `field :method, :partial, **options` | A column or summary line. The partial name picks a renderer (`:quantity`, `:check_mark`, `:bound_checkbox`, `:has_many`, and so on) |
| `aggregation :label, lambda` or `source:` | A total row. With `source:`, it uses SQL `SUM` on an unloaded relation, or sums in memory if the records are already loaded (no second query). `divisor:` and `precision:` handle units, such as seconds to hours |
| `flag :label, lambda, priority:, color:, cell_options:` | Highlights a row. When several flags match, results merge by priority, so the highest-priority color wins, and `cell_options` (such as `disabled: true` for approved hours) apply to the row's inputs |
| `custom_display_option :name, criteria, partial:` | Inserts an extra row after records that match, such as weekly subtotals or "approve this week" buttons |
| `filter_input` / `extra_filter_input` | Declares a filter widget for a model scope. It **raises when the class loads** if the model has no such scope, so a typo fails at boot, not in production |
| `sorter` | Allowlists a sort scope |
| `input_field` / `association_field` / `nested_resource` | Drives the generated forms (simple_form), including nested sub-forms |
| `history_tab` | Adds a paper_trail change-history tab |

## How a page renders

```mermaid
flowchart LR
    req["GET /batches"] --> ctrl["ApplicationController#index"]
    ctrl --> presenter["BatchPresenter, resolved by naming convention"]
    ctrl --> records["FilteredIndexing: scoped, preloaded, sorted records"]
    presenter --> table["application/_table partial"]
    records --> table
    table --> rows["each record: table row, flags merged by priority"]
    table --> cdo["custom display rows"]
    table --> totals["aggregations over the full filtered set"]
    rows --> lookup["render_field partial lookup"]
```

Field partials resolve from most to least specific, so any model or section can override a single cell's renderer
without touching the shared views:

```ruby
paths_to_try = [
  "#{record.class.table_name}/fields/#{field.section.name}/#{field.partial_name}",
  "#{record.class.table_name}/fields/#{field.partial_name}",
  "application/fields/#{field.section.name}/#{field.partial_name}",
  "application/fields/#{field.partial_name}",
  "application/fields/text"
]
```

Presenters resolve by convention, with a safe fallback: `"#{record.class.name}Presenter".safe_constantize&.new ||
ApplicationPresenter.new`. A model without a presenter still gets a working page.

## Inline editing over Turbo Streams

Any field can be made editable in place by switching its partial to a `bound_*` variant: checkbox, dropdown, number,
time, notes, or hours-and-minutes. No custom JavaScript is needed per field.

```mermaid
sequenceDiagram
    actor U as User
    participant S as bound-input (Stimulus)
    participant A as Api::RecordsController
    participant M as Model
    participant P as Presenter section

    U->>S: change / input / blur
    S->>S: debounce per input type (checkbox 0 ms, text 400 ms, number/time on blur)
    S->>A: PATCH /api/work_durations/42 (Accept: turbo-stream)
    A->>M: update (strong params, permission checks)
    A->>P: find the section named in the request
    A-->>S: turbo_stream: flash + replace this row (reloaded record)
    S->>S: capture focus, render stream, wait two frames, restore focus and selection
    S-->>U: row shows recalculated values, flags, and totals
```

The server re-renders the **whole row** from the same presenter section, so derived values update immediately. For
example, editing a clock-out time updates net hours, the auto-clock-out flag, and the weekly subtotal.
A `live-aggregate` Stimulus controller watches the table with a `MutationObserver` and recomputes the footer totals
when rows are replaced.

```ruby
def handle_turbo_stream
  presenter = ApplicationPresenter.for_presenter(@record)
  streams = [render_flash_message]

  # records without this presenter section aren't shown in a table row, so there's nothing to replace
  if presenter.section(section_name)
    streams << turbo_stream.replace(
      dom_id_for_table_row(@record),
      partial: 'application/table_row',
      # reload record to avoid passing on temporary, invalid data
      locals: { record: @record.reload, presenter:, section_name: }
    )
  end

  render turbo_stream: streams
end
```

The client side handles the details that make inline editing feel solid:

- **Per-type debouncing.** Checkboxes save instantly, and text saves after 400 ms. Number, date, and time inputs save
  on blur, because partial values like `1` on the way to `12` would otherwise save.
- **No lost edits.** Pending saves flush on `disconnect()`, which covers the element being replaced or the user
  navigating away, and on `visibilitychange` when the tab is hidden. The request uses `fetch(..., { keepalive: true })`
  so it can finish after the page unloads.
- **Focus survives the re-render.** Replacing a row destroys the input the user is in, so the controller captures
  the focused element's id and selection, renders the stream, waits two animation frames for Turbo to apply it, and
  restores focus.
- **Failed saves can retry.** If the `PATCH` fails, the "last saved" value is forgotten, so the next change sends again.

```js
const contentType = response.headers.get("Content-Type") || "";
if (contentType.includes("turbo-stream")) {
    const html = await response.text();
    const focus = captureFocus();
    Turbo.renderStreamMessage(html);
    // stream actions are applied on the next animation frame, so wait one extra frame to run after them
    await nextAnimationFrame();
    await nextAnimationFrame();
    restoreFocus(focus);
}
```

## Trade-offs

- **Consistency and speed over flexibility.** New models get full CRUD, filters, CSV, history, and inline editing
  almost for free, and every page behaves the same, which matters for non-technical staff. Pages that don't fit the
  table-and-tabs shape (the pick sheet, the dashboards) are built separately rather than forced into the DSL.
- **Flags run in Ruby, per record.** That's fine at Piccolo's page sizes. `Flag` already supports an `is_sql:` mode
  that evaluates against the whole relation, which is the path to take if a table ever gets large.
- **Partial lookup by convention** costs a few template lookups per cell, but templates are cached in production and
  the override points keep the shared views simple.

## Code

| File | What to look at |
|---|---|
| [code/application_presenter.rb](code/application_presenter.rb) | The class-level DSL, convention-based lookup, boot-time scope checks |
| [code/section.rb](code/section.rb) | Fields, aggregations, priority-merged flags, custom display options |
| [code/aggregation.rb](code/aggregation.rb) | SQL sum versus in-memory sum, depending on whether the records are loaded |
| [code/flag.rb](code/flag.rb) | Per-record and SQL flag modes |
| [code/bound-input_controller.js](code/bound-input_controller.js) | Debouncing, flushing, keepalive saves, focus restoration |
| [code/_bound_checkbox.html.erb](code/_bound_checkbox.html.erb) | How a bound field wires itself to the controller with data attributes |
