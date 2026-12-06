# Excerpt from app/models/dashboards/series/aggregate.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Counts (or sums, averages...) a model's records, optionally bucketed by date and broken
# down by a catalog grouping, and shapes the result the way chartkick.js expects.
#
# The shaping matters: `.group(col).group_by_week(:date).count` returns a hash keyed by
# [group, bucket] pairs, and chartkick.js does not split those into series -- it needs
# [{ name:, data: {} }, ...]. Everything else charts as a plain hash.
module Dashboards
  module Series
    class Aggregate < Base

      DEFAULT_RANGE = :quarter

      DATE_GROUPINGS = %i[group_by_day group_by_week group_by_month group_by_quarter group_by_year].freeze

      ATTRIBUTES = [*Base::ATTRIBUTES, :date_grouping, :group_by, :aggregation].freeze

      # Records whose grouping column is null still count for something, so they get a
      # slice rather than charting as a blank label.
      UNLABELLED = 'Unknown'.freeze

      attr_reader :date_grouping, :group_by, :aggregation

      # @param aggregation [Symbol, nil] a key in the model's catalog :aggregations; counts when nil
      def initialize(date_grouping: nil, group_by: nil, aggregation: nil, **base)
        # nil is meaningful: a pie chart breaks down totals by category with no time axis
        @date_grouping = date_grouping.presence&.to_sym
        @group_by = group_by.presence&.to_sym
        @aggregation = aggregation.presence&.to_sym
        super(**base)
      end

      def grouping = Catalog.grouping(@model_name, @group_by)

      def grouped? = @group_by.present?

      def time_series? = @date_grouping.present?

      # @return [Hash, Array<Hash>] a chartkick data source
      def chart_data
        # e.g. a stacked bar graph
        if grouped? && time_series?
          multi_series
        elsif grouped? # e.g. a pie chart
          counts.transform_keys { |name| label_for(name) }
        else
          counts # regular time series graph/histogram
        end
      end

      # The aggregate over the whole filtered range, ignoring groupings and date buckets.
      # @return [Numeric]
      def total = aggregate(relation)

      def to_h = super.merge(date_grouping: @date_grouping, group_by: @group_by, aggregation: @aggregation).compact

      private

      # counts is keyed by [group, bucket]; regroup into one series per group.
      def multi_series
        counts.group_by { |(name, _bucket), _value| name }
              .map { |name, rows| { name: label_for(name), data: rows.to_h { |(_, bucket), value| [bucket, value] } } }
      end

      def counts
        @counts ||= aggregate(grouped_relation)
      end

      # @return [Array(Symbol, Symbol), nil] the aggregation method (i.e., sum, average, etc.) and the column to aggregate
      def aggregation_function = model_settings.dig(:aggregations, @aggregation)

      def aggregate(relation)
        return relation.count unless @aggregation

        function, column = aggregation_function
        relation.public_send(function, column)
      end

      def grouped_relation
        relation = self.relation

        if (grouping = self.grouping)
          relation = relation.joins(grouping[:joins]) if grouping[:joins]
          relation = relation.group(grouping[:column])
        end

        return relation unless time_series?

        relation = relation.joins(date_join) if date_join.present?

        relation.public_send(@date_grouping, date_attribute)
      end

      # The association to join when the date lives on a parent record, e.g., an order item
      # bucketed by its order's ship_date. A fact about the model, not a choice the series makes.
      def date_join = model_settings[:date_join]

      # Enum columns chart under their raw values, so map them to names when the catalog
      # grouping provides a lookup.
      def label_for(value)
        return UNLABELLED if value.nil?

        labels&.fetch(value, nil) || value
      end

      def labels
        return @labels if defined?(@labels)

        @labels = grouping&.fetch(:labels, nil)&.call
      end

      def validate!
        super

        if @date_grouping && DATE_GROUPINGS.exclude?(@date_grouping)
          raise InvalidWidget, "unknown date grouping #{@date_grouping.inspect}"
        end
        raise InvalidWidget, "#{@model_name} has no date to bucket by" if time_series? && date_attribute.nil?
        raise InvalidWidget, "#{@model_name} cannot be aggregated by #{@aggregation.inspect}" if @aggregation && aggregation_function.nil?

        return if !grouped? || grouping

        raise InvalidWidget, "#{@model_name} cannot be grouped by #{@group_by.inspect}"
      end

    end
  end
end
