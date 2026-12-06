# Excerpt from app/presenters/application_presenter/section.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

class ApplicationPresenter

  # Presenter sections are the discrete units for the view layer
  # They act as tables, summaries, tabs, etc.
  class Section
    attr_reader :name, :fields, :aggregations, :flags, :custom_display_options, :presenter

    def initialize(presenter, name)
      @presenter = presenter
      @name = name
      @aggregations = []
      @fields = []
      @flags = []
      @custom_display_options = []

      # internal variables
      @custom_display_hash = {}
      yield self
    end

    def field_labels
      fields.map(&:label)
    end

    def field(method_name, partial_name = nil, options = {})
      field = Field.new(self, method_name, partial_name, options)
      @fields |= [field]
    end

    # @param label [String, Symbol]
    # @param aggregation_method [Proc, nil]
    # @param options [Hash]
    def aggregation(label, aggregation_method = nil, **options)
      aggregation = Aggregation.new(label, aggregation_method, options)
      @aggregations |= [aggregation]
    end

    # @param label [String, Symbol]
    # @param flag_method [Proc]
    # @param options [Hash]
    def flag(label, flag_method, **options)
      flag = Flag.new(label, flag_method, options)
      @flags |= [flag]
    end

    # register a custom display option
    # @param name [Symbol] makes it clear in the presenter, maybe we'll use this somewhere idk
    # @param criteria [Proc<ApplicationRecord,Integer>] a callback function to determine when the action is applied
    # @param action [Symbol] which of the default actions to apply
    # @param options [Hash] specify a partial to render
    def custom_display_option(name, criteria, action: nil, partial: nil, **options)
      raise ArgumentError, 'must have an action or a partial' unless action || partial
      custom_display_option = CustomDisplayOption.new(name, criteria, action:, partial:, options:)
      @custom_display_options |= [custom_display_option]
    end

    def custom_display_options?
      @custom_display_options.present?
    end

    def flags?
      @flags.present?
    end

    # Returns all results (color, cell_options, etc.) for the record based on the flags
    # @param record [ApplicationRecord]
    # @return [Hash]
    def all_flag_results(record)
      results = check_flags(record)
      priority_merged = {}
      # go in increasing order of priority, because merge will overwrite any duplicates
      keys = results.keys.sort.reverse
      keys.each do |k|
        priority_merged.merge!(results[k])
      end

      priority_merged
    end

    # @param record [ApplicationRecord]
    # @return [String, nil]
    def color_result(record)
      results = check_flags(record)
      priorities = results.keys.sort
      priorities.each do |p|
        # go in order of priority and return the first color that's present
        color = results[p][:color]
        return color if color.present?
      end
      nil
    end

    # @param row_number [Integer]
    # @param record [ApplicationRecord]
    # @return [Array]
    def check_display(record, row_number, options = {})
      # TODO: eventually instantiate a hash/array once with all of the procs/ and map or idk something faster than
      #   iterating OR generate a list of what would apply- all odd row numbers, records with dates == Date.current etc.
      #   almost like compiling the custom display options then just doing an includes or basic comparison?
      #   how much improvement do we get?
      @custom_display_options.each do |cdo|
        next unless cdo.meets_criteria?(record, row_number, options)

        # If we want to be able to do multiple things to a single row, we need to return an array of actions and an
        # array of partials (i.e. actions += cdo.action, return actions)
        return cdo.action, cdo.partial, cdo.options
      end
      [nil, nil, {}]
    end

    # TODO: Take SQL as methods so we can query for all the records at once and return a single hash? Just something that isn't a whole loop,
    #   since this is a loop of m flags running for all n records, i.e. O(n*m),
    #   i.e. instead of "->(wd) {wd.supervisor_approved?}" => "where(supervisor_approved: true)

    # Check all flag against the record and return results
    # @param record [ApplicationRecord]
    # @return [Hash]
    def check_flags(record)
      results = {}
      @flags.each do |f|
        results[f.priority] = f.results_hash if f.check_flag(record)
      end
      results
    end

  end
end
