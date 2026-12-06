# Excerpt from app/models/dashboards/widget_builder.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# The one place dashboard widgets are constructed. Turns a definition -- a Catalog::WIDGETS
# entry, a saved DashboardWidget#config, or both merged -- into a series (the data side)
# and the widget that draws it (the presentation side).
#
#   WidgetBuilder.build(:batches_per_week)                    # catalog entry
#   WidgetBuilder.build(:batches_per_week, range: :year)      # catalog entry + series shorthand override
#   WidgetBuilder.build(chart_type: :pie_chart,               # inline one-off
#                       series: { model: 'Order', group_by: :contact_kind })
#
# A definition's :type picks the widget class and its series' :type picks the series
# class, defaulting to the series the widget type is best served by. Any pairing works as
# long as the series answers the primitives the widget `requires`.
module Dashboards
  class WidgetBuilder

    DEFAULT_WIDGET_TYPE = :graph

    WIDGET_TYPES = {
      graph: Widget::Graph,
      list: Widget::List
    }.freeze

    SERIES_TYPES = {
      aggregate: Series::Aggregate,
      records: Series::Records
    }.freeze

    # Series keys a definition may write at the top level as shorthand for a single series.
    SERIES_KEYS = SERIES_TYPES.values.flat_map { |series_class| series_class::ATTRIBUTES }.uniq.freeze

    class << self

      # @param key [Symbol, String, nil] a Catalog::WIDGETS key
      # @param overrides [Hash] any part of the definition, deep merged over the catalog entry
      # @return [Widget::Base]
      # @raise [InvalidWidget]
      def build(key = nil, **overrides)
        definition = normalize(catalog_entry(key)).deep_merge(normalize(overrides))
        definition.delete(:key)

        widget_class = widget_class_for(definition.delete(:type))
        series = Array.wrap(definition.delete(:series)).map do |series_definition|
          build_series(series_definition, default_type: widget_class.default_series_type)
        end

        widget_class.new(key: key.presence&.to_sym, series:, **widget_class.extract_attributes(definition))
      end

      # @param record [DashboardWidget]
      # @return [Widget::Base]
      def from_record(record) = build(record.catalog_key.presence, **record.config.to_h)

      # Rebuilds a graph's series from an /api/graph_data request. Only aggregate series
      # travel over the wire, and they run the same validation as every other path.
      # @param params [ActionController::Parameters]
      # @return [Series::Aggregate]
      def from_params(params) = Series::Aggregate.from_params(params)

      private

      def catalog_entry(key)
        return {} if key.blank?

        Catalog::WIDGETS[key.to_sym] or raise InvalidWidget, "unknown widget #{key.inspect}"
      end

      # Symbolizes keys (jsonb hands back strings) and moves top-level series shorthand into
      # :series, so `range: :year` and `series: { range: :year }` mean the same thing.
      def normalize(definition)
        definition = definition.to_h.deep_symbolize_keys
        shorthand = definition.slice(*SERIES_KEYS)
        return definition if shorthand.empty?

        if definition[:series].is_a?(Array)
          raise InvalidWidget, "series shorthand (#{shorthand.keys.join(', ')}) is ambiguous with more than one series"
        end

        definition.except(*SERIES_KEYS).merge(series: (definition[:series] || {}).merge(shorthand))
      end

      def widget_class_for(type)
        type = type.presence&.to_sym || DEFAULT_WIDGET_TYPE
        WIDGET_TYPES[type] or raise InvalidWidget, "unknown widget type #{type.inspect}"
      end

      def build_series(definition, default_type:)
        definition = definition.to_h.symbolize_keys
        type = definition.delete(:type).presence&.to_sym || default_type
        series_class = SERIES_TYPES[type] or raise InvalidWidget, "unknown series type #{type.inspect}"

        series_class.new(**series_class.extract_attributes(definition))
      end

    end

  end
end
