# Excerpt from app/presenters/application_presenter/aggregation.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# frozen_string_literal: true

class ApplicationPresenter
  # :nodoc:
  class Aggregation

    attr_reader :aggregation_method, :source, :divisor, :precision, :options

    # @param label [String, Symbol]
    # @param aggregation_method [Proc, nil]
    def initialize(label, aggregation_method = nil, options = {})
      # @section = section
      @label = label
      @aggregation_method = aggregation_method
      @custom_label = options[:label]

      @source = options[:source]
      @divisor = options[:divisor] || 1
      @precision = options[:precision]

      @options = options
    end

    def label
      @custom_label || @label.to_s.humanize
    end

    def aggregate(collection)
      if @aggregation_method.respond_to? :call
        @aggregation_method.call(collection)
      elsif source
        raw = if use_loaded_records_for_sum?(collection)
                collection.to_a.map { |r| r.public_send(source) }.compact.sum
              elsif collection.respond_to?(:sum)
                collection.sum(source)
              else
                collection.map { |r| r.public_send(source) }.compact.sum
              end
        val = raw / divisor.to_f
        precision ? val.round(precision).to_s : val.to_s
      end
    end

    private

    def use_loaded_records_for_sum?(collection)
      collection.is_a?(Array) || (collection.respond_to?(:loaded?) && collection.loaded?)
    end

  end
end
