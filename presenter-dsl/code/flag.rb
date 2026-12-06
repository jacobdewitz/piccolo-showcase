# Excerpt from app/presenters/application_presenter/flag.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# frozen_string_literal: true

class ApplicationPresenter
  # :nodoc:
  class Flag

    attr_reader :label, :aggregation_method, :priority, :color, :options

    DEFAULT_FLAG_COLOR = 'red'
    DEFAULT_PRIORITY = 100

    # @param label [String, Symbol]
    # @param flag_method [Proc]
    # @param options [Hash]
    def initialize(label, flag_method, options = {})
      @label = label
      @flag_method = flag_method
      @priority = options[:priority] || DEFAULT_PRIORITY
      @color = options[:color] || DEFAULT_FLAG_COLOR
      @flag_method_is_sql = options[:is_sql]
      @options = options
    end

    # This will call the method on a record to check if it should be flagged in the table or not
    # A return value of true will be flagged, false/nil or otherwise- not flagged
    # i.e. lambda {|record| record.cost > 10}  -  the row will be flagged if the cost is above 10
    # @param record [ApplicationRecord]
    # @return [Boolean]
    def check_flag(record)
      begin
        @flag_method.call(record)
      rescue StandardError => e
        Rails.logger.warn "error checking flag: #{e}"
        false
      end
    end

    # @param relation [ActiveRecord::Relation]
    # @return [ActiveRecord::Relation, Array<ApplicationRecord>]
    def check_all_for_flag(relation)
      if @flag_method_is_sql
        @flag_method.call(relation)
      else
        # if it needs to run as a ruby method just map it on to the relation
        relation.map { |record| check_flag(record) }
      end
    end
    
    def results_hash
      { **@options }
    end

  end
end
