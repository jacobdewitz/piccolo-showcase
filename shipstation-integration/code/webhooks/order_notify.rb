# Excerpt from app/integrations/shipstation/webhooks/order_notify.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Webhooks

    # Handle order webhook notification from ShipStation. Follow the included resource path to get the data from
    # ShipStation, parse it, and create or update our orders with it.
    class OrderNotify < Handler

      private

      # @return [Array<Order>] the orders that were created or updated
      def handle(data)
        Adapter::Order.list(data).filter_map do |ship_station_order|
          Orders::Upsert.call(ship_station_order)
        rescue ActiveRecord::ActiveRecordError => e
          # keep going so one bad order doesn't stop the rest of the batch
          Rails.logger.warn do
            "Couldn't save ShipStation order #{ship_station_order.ship_station_order_id}: #{e.class}: #{e.message}"
          end
          nil
        end
      end

    end
  end
end
