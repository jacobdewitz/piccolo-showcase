# Excerpt from app/integrations/quickbooks_integration/adapter/invoice/order.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Adapter
    class Invoice < Base

      # Handles interconverting our Order fields to QB order data
      class Order < Base

        attr_reader :contact, :pricing_scheme

        # consolidated and sorted the way they appear on the invoice
        # @return [Array<Adapter::Invoice::OrderItem>]
        attr_reader :line_items

        delegate :date, :discount_percent, to: :@order

        # @param order [::Order]
        # @param item_ids [Hash{String => String}] QB item name => item id
        def initialize(order, item_ids:)
          @order = order
          @contact = @order.contact
          @item_ids = item_ids
          super()
        end

        def raw_order
          @order
        end

        def discount?
          discount_percent.present?
        end

        # consolidate and sort order items then wrap them each with the adapter
        def populate_fields
          @pricing_scheme = determine_pricing_scheme
          @line_items = consolidate_order_items.map do |order_item|
            OrderItem.new(order_item, pricing_scheme: @pricing_scheme, item_ids: @item_ids)
          end
        end

        private

        def determine_pricing_scheme
          return if @contact.nil?

          if @contact.pricing_scheme.blank? || @contact.pricing_scheme == 'same_as_shipping_method'
            @contact.default_shipping_method
          else
            @contact.pricing_scheme
          end
        end

        # Consolidate jars and cases. If we have a line item for 2 Cases of KC and another for 6 jars KC, convert
        # them to one with 2.5 cases KC
        # @return [Array<::OrderItem>] unsaved, one per recipe and size
        def consolidate_order_items
          # { [recipe, 'cases'] => 2.5, [recipe, 'bulk_1gal'] => 6 }
          totals = Hash.new(0)
          @order.order_items.includes(:recipe).each do |item|
            if item.jars?
              totals[[item.recipe, 'cases']] += ::OrderItem.jars_to_cases(item.quantity)
            else
              totals[[item.recipe, item.size]] += item.quantity
            end
          end

          sorted = totals.sort_by { |(recipe, _size), _quantity| recipe.sales_order_weight || Float::INFINITY }
          sorted.map { |(recipe, size), quantity| ::OrderItem.new(recipe:, size:, quantity:) }
        end

      end
    end
  end
end
