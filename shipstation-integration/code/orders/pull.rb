# Excerpt from app/integrations/shipstation/orders/pull.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Orders

    # Pulls the latest ShipStation data for orders that are already in ShipStation and updates them with it
    class Pull

      # @!attribute [r] updated
      #   @return [Array<Order>] Orders that successfully updated
      # @!attribute [r] failed
      #   @return [Array<Order>] Orders that failed to upaate
      Result = Data.define(:updated, :failed) do
        def success? = failed.empty?
      end

      # @param orders [Enumerable<Order>] orders to be updated with their ShipStation data
      # @param with_shipments [Boolean] also pull the orders' shipping labels (one more request per order)
      def self.call(...) = new(...).call

      # @param orders [Enumerable<Order>]
      # @param with_shipments [Boolean] also pull the orders' shipping labels (one more request per order)
      # @param client [ShipStation::Client]
      def initialize(orders:, with_shipments: false, client: Client)
        @orders = orders
        @with_shipments = with_shipments
        @client = client
      end

      # V1 can only look orders up one at a time, so this makes a request per order (two with shipments).
      # @return [Result]
      def call
        updated = []
        failed = []

        @orders.each do |order|
          next unless order.ship_station?

          if pull(order)
            updated << order
          else
            failed << order
          end
        end

        Result.new(updated:, failed:)
      end

      private

      # @param order [Order]
      # @return [Boolean] whether the order was updated
      def pull(order)
        data = @client.get_order(order.ship_station_id)
        return false unless data

        # we don't really want to alter order items unless we're receiving a new order from WooCommerce.
        order.update_with_ship_station_data!(Adapter::Order.new(data), create_order_items: false)
        pull_shipments(order) if @with_shipments
        true
      rescue Adapter::Base::InvalidPayload, ActiveRecord::ActiveRecordError => e
        Rails.logger.warn { "Couldn't update order ##{order.id} from ShipStation: #{e.message}" }
        false
      end

      # @param order [Order]
      def pull_shipments(order)
        data = @client.list_shipments(order.ship_station_id)
        return unless data

        order.update_with_ship_station_shipments!(Adapter::Shipment.list(data), replace: true)
      end

    end
  end
end
