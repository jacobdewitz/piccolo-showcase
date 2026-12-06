# Excerpt from app/models/dashboards/widget/list.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# A short list of records, each row drawn with the same field partials the presenter
# tables use (PresentersHelper#render_field), so a row can carry a link, a phone button,
# or an action like "Create order in ShipStation".
#
# Rows are described either inline with :columns or by naming a section on the model's
# presenter. Either way they render as one :dashboard_widget section, so a model can give
# a field a dashboard-specific look at <table>/fields/dashboard_widget/_<partial>.
module Dashboards
  module Widget
    class List < Base

      SECTION_NAME = :dashboard_widget

      ATTRIBUTES = [*Base::ATTRIBUTES, :columns, :section, :empty_message].freeze

      self.default_series_type = :records
      requires :records

      # @return [ApplicationPresenter::Section]
      attr_reader :section

      # @param columns [Array<Array>] presenter field arguments: [method_name, partial_name, options]
      # @param section [Symbol, nil] a section on the model's presenter, in place of columns
      def initialize(series:, columns: nil, section: nil, empty_message: nil, **base)
        @columns = columns.presence
        @section_name = section.presence&.to_sym
        @empty_message = empty_message
        super(series:, **base)

        @section = build_section
      end

      # @return [Array<ApplicationRecord>]
      def records = series.records

      # @return [Array<ApplicationPresenter::Field>]
      def fields = @section.fields

      def empty_message = @empty_message.presence || "No #{title.downcase} right now."

      def to_h = super.merge(columns: @columns, section: @section_name, empty_message: @empty_message).compact

      private

      def presenter_class = ApplicationPresenter.for_presenter(series.model_class.name)

      def build_section
        field_arguments = @columns ? @columns.map { |column| normalize_column(column) } : presenter_section_fields

        ApplicationPresenter::Section.new(presenter_class, SECTION_NAME) do |section|
          field_arguments.each { |arguments| section.field(*arguments) }
        end
      end

      def presenter_section_fields
        source = presenter_class.sections.find { |section| section.name == @section_name }
        raise InvalidWidget, "#{presenter_class} has no #{@section_name.inspect} section" if source.nil?

        source.fields.map { |field| [field.method_name, field.partial_name, field.options] }
      end

      # Columns read back from jsonb have string keys and values.
      def normalize_column(column)
        method_name, partial_name, options = Array.wrap(column)
        [method_name.to_sym, partial_name.presence&.to_sym, (options || {}).to_h.symbolize_keys]
      end

      def validate!
        super
        return if @columns.present? ^ @section_name.present?

        raise InvalidWidget, 'a list widget needs either columns or a section, not both'
      end

    end
  end
end
