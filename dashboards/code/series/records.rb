# Excerpt from app/models/dashboards/series/records.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Reads a short, ordered list of a model's records, e.g. the 15 most recent UPS orders
# that aren't in ShipStation. Undated unless the definition gives it a range or dates.
module Dashboards
  module Series
    class Records < Base

      DEFAULT_LIMIT = 10
      MAX_LIMIT = 50

      DIRECTIONS = %i[asc desc].freeze

      ATTRIBUTES = [*Base::ATTRIBUTES, :sort, :limit, :includes].freeze

      attr_reader :sort_scope, :sort_direction, :limit, :includes

      # @param sort [Symbol, Array(Symbol, Symbol), nil] a catalog-listed sort scope, optionally with a direction
      # @param includes [Array<Symbol>] associations to preload, on top of the model's to_s_includes
      def initialize(sort: nil, limit: nil, includes: nil, **base)
        @sort_scope, @sort_direction = Array(sort).map { |part| part.to_s.presence&.to_sym }
        @limit = (limit.presence || DEFAULT_LIMIT).to_i.clamp(1, MAX_LIMIT)
        @includes = Array(includes).compact_blank.map(&:to_sym)
        super(**base)
      end

      # @return [Array<ApplicationRecord>]
      def records
        @records ||= begin
                       relation = self.relation
                       relation = relation.public_send(@sort_scope, *@sort_direction) if @sort_scope

                       associations = model_class.to_s_includes | @includes
                       relation = relation.includes(*associations) if associations.any?

                       relation.limit(@limit).to_a
                     end
      end

      def to_h
        super.merge(sort: [@sort_scope, @sort_direction].compact.presence, limit: @limit,
                    includes: @includes.presence).compact
      end

      private

      def validate!
        super

        if @sort_scope && model_settings.fetch(:sorts, []).exclude?(@sort_scope)
          raise InvalidWidget, "#{@model_name} cannot be sorted by #{@sort_scope.inspect}"
        end
        if @sort_direction && DIRECTIONS.exclude?(@sort_direction)
          raise InvalidWidget, "unknown sort direction #{@sort_direction.inspect}"
        end

        unknown = @includes.reject { |association| model_class.reflect_on_association(association) }
        return if unknown.empty?

        raise InvalidWidget, "#{@model_name} has no association(s) #{unknown.map(&:inspect).join(', ')}"
      end

    end
  end
end
