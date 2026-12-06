# Excerpt from app/integrations/shipstation/orders/upsert.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Orders

    # Creates or updates our order (with its items and contact) from a ShipStation order. This is how orders from
    # the store (WooCommerce => ShipStation => here) get into Piccolo.
    class Upsert

      RETRY_LIMIT = 2

      def self.call(...) = new(...).call

      # @param ship_station_order [ShipStation::Adapter::Order]
      # @param create_order_items [Boolean] replace the order's items with the ones in ShipStation
      def initialize(ship_station_order, create_order_items: true)
        @ship_station_order = ship_station_order
        @create_order_items = create_order_items
      end

      # @return [Order]
      def call
        attempts = 0
        begin
          # A savepoint, so the retry still works when we're inside another transaction
          ::Order.transaction(requires_new: true) do
            # The order and item webhooks for a new order arrive together, so lock to update them one at a time
            # TODO: assess risk of a deadlock. We already enforce unique ship_station_id on orders so only one will commit anyway
            order = ::Order.lock.find_or_initialize_by(ship_station_id: @ship_station_order.ship_station_order_id)
            order.update_with_ship_station_data!(@ship_station_order, create_order_items: @create_order_items)
            order
          end
        rescue ActiveRecord::RecordNotUnique
          # The other webhook created the order first, so the retry finds and updates it
          attempts += 1
          retry if attempts < RETRY_LIMIT
          raise
        end
      end

    end
  end
end
