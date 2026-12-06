# Excerpt from app/models/dashboards/widget/graph.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# A chartkick chart, with buttons that redraw it over another range.
#
# The data is rendered server side so the page paints without a round trip; the range
# buttons then refresh it from /api/graph_data, which rebuilds the series from
# Series::Base#to_params.
module Dashboards
  module Widget
    class Graph < Base

      CHART_TYPES = %i[line_chart column_chart bar_chart pie_chart area_chart].freeze

      ATTRIBUTES = [*Base::ATTRIBUTES, :chart_type, :x_title, :y_title].freeze

      self.default_series_type = :aggregate
      # needs the implementation (Series) to be able to generate chart_data,
      requires :chart_data, :to_params, :with

      attr_reader :chart_type, :options

      # Keys a graph doesn't define are chartkick options, so none are unknown.
      def self.extract_attributes(definition) = definition

      # @param options [Hash] passed straight through to the chartkick helper
      def initialize(series:, key: nil, title: nil, width: 1, chart_type: nil, x_title: nil, y_title: nil, **options)
        @chart_type = chart_type&.to_sym
        @x_title = x_title
        @y_title = y_title
        @options = options
        super(series:, key:, title:, width:)
      end

      # @return [Hash, Array<Hash>] a chartkick data source
      def chart_data = series.chart_data

      # Deterministic so the chartkick element id and the Stimulus chartId value always agree.
      def chart_id
        @chart_id ||= ['widget', @key || series.model_name.underscore, @chart_type,
                       *series.to_params.values_at(:group_by, :range)].compact.join('-').dasherize
      end

      # Options passed straight through to the chartkick helper.
      def chart_options = @options.merge(title:, xtitle: @x_title, ytitle: @y_title).compact

      def data_url(range: series.to_params[:range])
        Rails.application.routes.url_helpers.api_graph_data_path(series.with(range:).to_params)
      end

      # @return [Array<Hash>] one entry per range button, for _graph_buttons
      def range_buttons
        @range_buttons ||= if fixed_dates? || current_range.nil?
                             []
                           else
                             Series::Base::RANGES.keys.map do |name|
                               { name:, label: name.to_s.titleize, url: data_url(range: name), active: name == current_range }
                             end
                           end
      end

      def to_h = super.merge(chart_type: @chart_type, x_title: @x_title, y_title: @y_title, **@options).compact

      private

      def current_range = series.to_params[:range]

      def fixed_dates? = series.to_params.values_at(:date_range_start, :date_range_end).any?

      def default_title = "#{super} by #{range_label}"

      def range_label = series.to_params[:date_grouping].to_s.delete_prefix('group_by_').presence&.titleize || 'Total'

      def validate!
        super
        raise InvalidWidget, "unknown chart type #{@chart_type.inspect}" if CHART_TYPES.exclude?(@chart_type)
      end

    end
  end
end
