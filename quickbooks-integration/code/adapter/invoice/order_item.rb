# Excerpt from app/integrations/quickbooks_integration/adapter/invoice/order_item.rb (Piccolo). Shared for portfolio
# review; see NOTICE.md. Customer-specific naming exceptions are generalized.

module QuickbooksIntegration
  module Adapter
    class Invoice < Base
      class OrderItem < Base

        # Exceptions to QB's usual item naming, e.g. a recipe whose code differs for some sizes
        RECIPE_CODE_EXCEPTIONS_MAP = {
          'xy' => { '26' => 'x', '1g' => 'x' }
        }.freeze

        # we want to expose all the usual fields one of our order items has, plus the generated QB-specific ones
        # @!attribute qb_name [String, nil] the QB item name, e.g. 'bd-dist15'. Nil if the pricing scheme or size
        #   doesn't map to QB
        # @!attribute quickbooks_id [String, nil] nil if QB doesn't have an item with that name
        attr_reader :recipe, :size, :quantity, :qb_name, :quickbooks_id

        # @param order_item [::OrderItem]
        # @param pricing_scheme [String] the parent order passes in the pricing scheme
        # @param item_ids [Hash{String => String}] QB item name => item id
        def initialize(order_item, pricing_scheme:, item_ids:)
          @order_item = order_item
          @pricing_scheme = pricing_scheme
          @item_ids = item_ids
          super()
        end

        def populate_fields
          @recipe = @order_item.recipe
          @size = @order_item.size
          @quantity = @order_item.quantity
          @qb_name = generate_item_qb_name_string
          @quickbooks_id = @item_ids[@qb_name] if @qb_name
        end

        # e.g. "2.5 cases Kimchi"
        def to_s
          amount = (@quantity % 1).zero? ? @quantity.to_i : @quantity.round(2)
          "#{amount} #{@size.to_s.humanize(capitalize: false)} #{@recipe&.name}"
        end

        private

        # Build the full string
        # for example, an order item for cases of beets (15oz jars) for distributors would become: bd-dist15
        def generate_item_qb_name_string
          pricing_scheme_prefix = PRICING_SCHEMES_TO_QB_VARIANTS[@pricing_scheme.to_s.downcase]
          converted_size = converted_size_string
          return if pricing_scheme_prefix.nil? || converted_size.nil?

          code = @recipe.code.downcase
          pricing_scheme_letter = pricing_scheme_prefix.first

          # Exceptions to the usual naming patterns they use in QB.
          code = RECIPE_CODE_EXCEPTIONS_MAP.dig(code, converted_size) || code
          # ... one account-specific price list naming exception omitted ...

          # they don't add the extra letter if it's bulk, ie: Beets-5gal => b-ups5g (instead of bu-ups5g)
          pricing_scheme_letter = '' if converted_size.include?('g')

          "#{code}#{pricing_scheme_letter}-#{pricing_scheme_prefix}#{converted_size}"
        end

        # @return [String, nil] jar size in ounces for jars and cases, '1g' or '5g' for bulk
        def converted_size_string
          if %w[cases jars].include?(@size)
            @order_item.product_oz_value.to_s
          else
            PICCOLO_TO_QB_SIZES[@size]&.delete_suffix('al')
          end
        end

      end
    end
  end
end
