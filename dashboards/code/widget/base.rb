# Excerpt from app/models/dashboards/widget/base.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# The presentation side of a dashboard widget: what it's called, how wide it is, and how
# it draws its data. Plain value object, no database.
#
# A widget holds one or more series (the data side) and builds itself from their
# primitives. Each widget class declares the primitives it needs with `requires`, so any
# series that answers them can back it. Build widgets through Dashboards::WidgetBuilder.
module Dashboards
  module Widget
    class Base

      ATTRIBUTES = %i[title width height].freeze

      # the series primitives this widget builds itself from
      class_attribute :required_primitives, instance_writer: false, default: []
      # the series type this widget is best served by, when a definition doesn't name one
      class_attribute :default_series_type, instance_writer: false

      attr_reader :key, :width, :height, :series_list

      #--- CLASS METHODS ---------------------------------------------------------------------------------------------

      # These are the required methods the linked Series object must implement for this widget to work.
      def self.requires(*primitives)
        self.required_primitives = required_primitives | primitives
      end

      # @return [Symbol] this class's key in WidgetBuilder::WIDGET_TYPES
      def self.type = name.demodulize.underscore.to_sym

      # @param definition [Hash{Symbol => Object}] the definition, less its key, type, and series
      # @return [Hash] the keywords this class's constructor takes
      # @raise [InvalidWidget] for keys this class doesn't define
      def self.extract_attributes(definition)
        unknown = definition.keys - self::ATTRIBUTES
        raise InvalidWidget, "unknown #{type} widget option(s): #{unknown.join(', ')}" if unknown.any?

        definition
      end

      #--- INSTANCE METHODS ------------------------------------------------------------------------------------------

      # @param series [Series::Base, Array<Series::Base>]
      # @param key [Symbol, nil] the Catalog::WIDGETS key it was built from
      def initialize(series:, key: nil, title: nil, width: 1, height: 1)
        @series_list = Array.wrap(series)
        @key = key&.to_sym
        @title = title
        @width = width.to_i.clamp(1, 3)
        @height = height.to_i.clamp(1, 2)

        validate!
      end

      def type = self.class.type

      # @return [Series::Base] the widget's first (usually only) series
      def series = @series_list.first

      def title = @title.presence || default_title

      def dom_id = ['widget', @key || series.model_name.underscore, type].join('-').dasherize

      def to_partial_path = "dashboards/widgets/#{type}"

      # Round-trips through WidgetBuilder, so this is also the shape stored in
      # DashboardWidget#config.
      def to_h
        series = @series_list.map(&:to_h)
        { type:, title: @title, width: @width, height: @height, series: series.one? ? series.first : series }.compact
      end

      private

      #--- PRIVATE METHODS -------------------------------------------------------------------------------------------

      # use the user-facing names for models in the backup/default title
      def default_title = series.model_class.user_facing_model_name.pluralize

      def validate!
        raise InvalidWidget, "a #{type} widget needs a series" if @series_list.empty?

        @series_list.each do |series|
          missing = required_primitives.reject { |primitive| series.respond_to?(primitive) }
          next if missing.empty?

          raise InvalidWidget, "a #{type} widget can't draw a #{series.type} series (it has no #{missing.join(', ')})"
        end
      end

    end
  end
end
