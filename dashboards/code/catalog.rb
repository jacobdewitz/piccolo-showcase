# Excerpt from app/models/dashboards/catalog.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# The set of models a dashboard widget is allowed to query, and the named widget
# definitions the analytics dashboard is built from.
#
# MODELS doubles as the security allowlist for Api::GraphDataController and for saved
# DashboardWidget configs: the params that travel over the wire are catalog keys, never
# table, column, or scope names the catalog hasn't listed.
module Dashboards
  module Catalog

    # Each entry describes one queryable model.
    #
    # :date_attribute - the column groupdate buckets on. Must match the column the model's
    #                   with_from_date/with_to_date scopes filter, so every model with one
    #                   has to register both (see SharedScopes). Models without one can only
    #                   back undated series, e.g. a list widget.
    # :groupings      - the closed set of breakdowns a widget may group by. :labels is for
    #                   enum columns, which would otherwise chart under their raw values.
    # :aggregations   - named [function, column] pairs a series may use instead of count.
    # :filters        - argument-free model scopes a series may apply.
    # :sorts          - sort_by scopes a list series may order by; each takes a direction.

    # common groupings
    GROUPINGS = {
      recipe_code: { label: 'Recipe', joins: :recipe, column: 'recipes.code' },
      ingredient_name: { label: 'Ingredient', joins: :ingredient, column: 'ingredients.name' },
      supplier_name: { label: 'Supplier', joins: :supplier, column: 'suppliers.name' },
      contact_kind: {
        label: 'Customer Type',
        joins: :contact,
        column: 'contacts.kind',
        # Rails casts contacts.kind to its enum name, but key the lookup by the
        # stored integer as well so the labels hold either way.
        labels: lambda {
          Contact.kinds.flat_map { |name, value| [[name, name.humanize], [value, name.humanize]] }.to_h
        }
      }
    }

    MODELS = {
      'Batch' => {
        date_attribute: :date,
        groupings: %i[recipe_code],
        aggregations: { barrel_count: [:sum, :barrels_started] }
      },
      'PackDate' => {
        date_attribute: :date,
        groupings: %i[recipe_code]
      },
      'PrepLot' => {
        date_attribute: :date,
        groupings: %i[ingredient_name]
      },
      'OrderItem' => {
        # date is held on the parent Order record
        date_attribute: 'orders.ship_date',
        date_join: :order,
        groupings: %i[recipe_code],
      },
      'Purchase' => {
        date_attribute: :date,
        groupings: %i[supplier_name]
      },
      'OrderRecipeTotal' => {
        date_attribute: 'orders.ship_date',
        date_join: :order,
        groupings: %i[recipe_code],
        aggregations: { case_equivalents: [:sum, :case_equivalents] }
      },
      'Order' => {
        # orders has no date column; Order overrides with_from_date/with_to_date to use ship_date
        date_attribute: :ship_date,
        groupings: %i[contact_kind],
        filters: %i[not_in_ship_station ups],
        sorts: %i[by_ship_date],
        # aggregations: { case_equivalents: [:sum, :barrels_started] }
      },
      'Contact' => {
        filters: %i[next_call_scheduled next_call_within_month in_quickbooks owes_quickbooks_balance],
        sorts: %i[by_next_call by_order_count by_last_interaction by_quickbooks_balance]
      }
    }.freeze

    # Named widget definitions, built by Dashboards::WidgetBuilder.
    #
    # :type    - a WidgetBuilder::WIDGET_TYPES key, :graph by default
    # :series  - the data side; a hash, or an array of them. Its own :type picks the
    #            series class, defaulting to the one the widget type is best served by.
    #            Series keys written at the top level are shorthand for a single series.
    #
    # Anything else belongs to the widget. A graph passes keys it doesn't define straight
    # through to the chartkick helper as chart options.
    WIDGETS = {
      batches_per_week: {
        title: 'Batches per Week',
        chart_type: :line_chart,
        y_title: 'Batches',
        label: 'batches',
        points: false,
        series: { model: 'Batch', date_grouping: :group_by_week, range: :quarter },
        # exclude_from_starters: true,
      },
      batch_barrels_per_week: {
        title: 'Batch Barrels per Week',
        chart_type: :line_chart,
        y_title: 'Batches',
        label: 'batches',
        points: false,
        series: { model: 'Batch', date_grouping: :group_by_week, aggregation: :barrel_count, range: :quarter }
      },
      batch_types_per_week: {
        title: 'Barrels Started By Recipe per Week',
        chart_type: :column_chart,
        y_title: 'Batches',
        stacked: true,
        series: {
          model: 'Batch',
          date_grouping: :group_by_week,
          group_by: :recipe_code,
          aggregation: :barrel_count,
          range: :quarter
        }
      },
      pack_dates_per_week: {
        title: 'Packing by Recipe',
        chart_type: :column_chart,
        y_title: 'Pack Dates',
        stacked: true,
        series: { model: 'PackDate', date_grouping: :group_by_week, group_by: :recipe_code, range: :quarter }
      },
      orders_by_customer_kind: {
        title: 'Orders by Customer Type',
        chart_type: :pie_chart,
        series: { model: 'Order', group_by: :contact_kind, range: :quarter }
      },
      orders_per_week: {
        title: 'Orders per Week',
        chart_type: :line_chart,
        y_title: 'Orders',
        label: 'orders',
        points: false,
        series: { model: 'Order', date_grouping: :group_by_week, range: :quarter }
      },
      order_customer_kind_per_week: {
        title: 'Order Type per Week',
        chart_type: :column_chart,
        y_title: 'Orders',
        label: 'orders',
        points: false,
        series: { model: 'Order', date_grouping: :group_by_week, group_by: :contact_kind, range: :quarter }
      },
      order_items_per_recipe_per_week: {
        title: 'Case-Equivalent Order Quantities Per Recipe per Week',
        chart_type: :column_chart,
        y_title: 'Case-Equivalents',
        stacked: true,
        series: { model: 'OrderRecipeTotal', date_grouping: :group_by_week, aggregation: :case_equivalents, group_by: :recipe_code, range: :quarter }
      },
      purchases_per_month: {
        title: 'Purchases per Month',
        chart_type: :column_chart,
        y_title: 'Purchases',
        series: { model: 'Purchase', date_grouping: :group_by_month, range: :year }
      },
      customer_overdue_balances: {
        type: :list,
        title: 'Outstanding Customer Balances',
        series: {
          model: 'Contact',
          filters: %i[owes_quickbooks_balance],
          sort: %i[by_quickbooks_balance desc],
          limit: 15
        },
        columns: [
          [:to_s, :show_link, { label: 'Contact' }],
          [:quickbooks_balance, :quickbooks_balance, { label: 'Balance' }],
          [:quickbooks_balance_synced_at, :time_ago, { label: 'Updated' }]
        ],
        empty_message: 'No customers owe anything in QuickBooks.'
      },
      orders_missing_ship_station: {
        type: :list,
        title: 'UPS Orders not in ShipStation',
        series: {
          model: 'Order',
          filters: %i[ups not_in_ship_station],
          sort: %i[by_ship_date desc],
          limit: 15
        },
        columns: [
          [:to_s, :show_link, { label: 'Order' }],
          [:ship_date, :date],
          [:ship_station, :ship_station, { label: 'ShipStation', hide_text: true }]
        ],
        empty_message: 'Every UPS order is in ShipStation.'
      },
      upcoming_calls: {
        type: :list,
        title: 'Upcoming Calls',
        series: {
          model: 'Contact',
          filters: %i[next_call_within_month],
          sort: %i[by_next_call],
          limit: 20
        },
        section: :dashboard_row
      }
    }.freeze

    # @return [Hash, nil]
    def self.model(model_name) = MODELS[model_name.to_s]

    # @return [Hash, nil] the grouping definition, or nil if the model or grouping is unknown
    def self.grouping(model_name, group_by)
      return nil if group_by.blank?

      # return the grouping definition only if the model includes it in its array of grouping options
      GROUPINGS[group_by.to_sym] if model(model_name)&.dig(:groupings)&.include? group_by.to_sym
    end

    # @return [Array<Symbol>] widget keys, for the "add a widget" picker
    def self.widget_keys = WIDGETS.keys

  end
end
