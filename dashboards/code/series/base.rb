# Excerpt from app/models/dashboards/series/base.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# The data side of a dashboard widget: which model's records to read and how to narrow
# them. A series validates its own definition against Dashboards::Catalog and never looks
# at the widget displaying it, so either side can grow without refactoring the other.
#
# Every series answers #relation, #to_params, and #with. Subclasses add the primitives a
# widget builds itself from, e.g. Aggregate#chart_data or Records#records.
module Dashboards
  module Series
    class Base

      RANGES = {
        week: 1.week,
        month: 1.month,
        quarter: 3.months,
        year: 1.year
      }.freeze

      # nil leaves a series undated unless its definition gives it a range or dates
      DEFAULT_RANGE = nil

      ATTRIBUTES = %i[model filters range date_range_start date_range_end].freeze

      attr_reader :model_name, :filters, :range, :date_range_start, :date_range_end

      #--- CLASS METHODS ---------------------------------------------------------------------------------------------

      # @return [Symbol] this class's key in WidgetBuilder::SERIES_TYPES
      def self.type = name.demodulize.underscore.to_sym

      # @param definition [Hash{Symbol => Object}]
      # @return [Hash] the keywords this class's constructor takes
      # @raise [InvalidWidget] for keys this class doesn't define
      def self.extract_attributes(definition)
        unknown = definition.keys - self::ATTRIBUTES
        raise InvalidWidget, "unknown #{type} series option(s): #{unknown.join(', ')}" if unknown.any?

        definition
      end

      # Rebuilds a series from request params. Runs the same validation as every other
      # path, since these params are user-controlled.
      # @param params [ActionController::Parameters]
      def self.from_params(params)
        new(**params.permit(*(self::ATTRIBUTES - [:filters]), filters: []).to_h.symbolize_keys.compact_blank)
      end

      #--- INSTANCE METHODS ------------------------------------------------------------------------------------------

      def initialize(model: nil, filters: nil, range: nil, date_range_start: nil, date_range_end: nil)
        @model_name = model.to_s.presence
        @filters = Array(filters).compact_blank.map(&:to_sym)
        @range = (range.presence || self.class::DEFAULT_RANGE)&.to_sym
        @date_range_start = parse_date(date_range_start, :date_range_start)
        @date_range_end = parse_date(date_range_end, :date_range_end)

        validate!
      end

      def type = self.class.type

      def model_class = @model_name.constantize

      def model_settings = Catalog.model(@model_name)

      def date_attribute = model_settings[:date_attribute]

      def dated? = [@range, @date_range_start, @date_range_end].any?(&:present?)

      # Explicit dates win over the range. Without a range, either end may be open.
      # @return [Range<Date>, nil] nil for an undated series
      def date_range
        return nil unless dated?
        return @date_range_start..@date_range_end unless @range

        to = @date_range_end || Date.current
        from = @date_range_start || (to - RANGES.fetch(@range))
        from..to
      end

      # The model's records narrowed by the date range and the catalog-listed filter scopes.
      # @return [ActiveRecord::Relation]
      def relation
        relation = model_class.all

        if (range = date_range)
          relation = relation.with_from_date(range.begin) if range.begin
          relation = relation.with_to_date(range.end) if range.end
        end

        @filters.reduce(relation) { |filtered, filter| filtered.public_send(filter) }
      end

      # Round-trips through WidgetBuilder, so this is also the shape stored in DashboardWidget#config.
      # @return [Hash]
      def to_h
        { type:, model: @model_name, filters: @filters.presence, range: @range,
          date_range_start: @date_range_start, date_range_end: @date_range_end }.compact
      end

      # @return [Hash] flat params for an endpoint to rebuild this series from -- catalog keys and enum values only
      def to_params = to_h.except(:type)

      # A copy with part of the definition changed, e.g. the same series over another range.
      # @return [Series::Base]
      def with(**changes) = self.class.new(**to_h.except(:type).merge(changes))

      private

      #--- PRIVATE METHODS -------------------------------------------------------------------------------------------

      def validate!
        raise InvalidWidget, "unknown model #{@model_name.inspect}" if model_settings.nil?
        raise InvalidWidget, "unknown range #{@range.inspect}" if @range && !RANGES.key?(@range)
        raise InvalidWidget, "#{@model_name} has no date to filter by" if dated? && date_attribute.nil?

        unknown = @filters - model_settings.fetch(:filters, [])
        return if unknown.empty?

        raise InvalidWidget, "#{@model_name} cannot be filtered by #{unknown.map(&:inspect).join(', ')}"
      end

      def parse_date(value, attribute)
        return nil if value.blank?
        return value.to_date if value.respond_to?(:to_date) && !value.is_a?(String)

        Date.iso8601(value.to_s)
      rescue Date::Error
        raise InvalidWidget, "#{attribute} is not a valid date"
      end

    end
  end
end
