# Excerpt from app/integrations/shipstation/webhooks/ship_notify.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Webhooks

    # Fires when labels are created in ShipStation. Saves the labels (with their tracking numbers) on our orders and
    # marks the orders' labels as printed.
    class ShipNotify < Handler

      private

      # @return [Array<Order>] the orders that were updated
      def handle(data)
        shipments_by_order_id = Adapter::Shipment.list(data).group_by(&:ship_station_order_id)

        ::Order.where(ship_station_id: shipments_by_order_id.keys).filter_map do |order|
          # A batch only has the new labels, so add them to the ones we already have
          order.update_with_ship_station_shipments!(shipments_by_order_id[order.ship_station_id], replace: false)
          order
        rescue ActiveRecord::ActiveRecordError => e
          Rails.logger.warn { "Couldn't save ShipStation shipments on order ##{order.id}: #{e.class}: #{e.message}" }
          nil
        end
      end

    end
  end
end
