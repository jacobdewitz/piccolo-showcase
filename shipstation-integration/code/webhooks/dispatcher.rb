# Excerpt from app/integrations/shipstation/webhooks/dispatcher.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Webhooks
    class Dispatcher

      HANDLERS = {
        WebhookPayload::NEW_ORDER_TYPE => OrderNotify,
        WebhookPayload::NEW_ITEM_TYPE => OrderItemNotify,
        WebhookPayload::NEW_SHIP_TYPE => ShipNotify,
        WebhookPayload::NEW_ITEM_SHIP_TYPE => ShipNotify
      }.freeze

      # Errors are logged rather than raised so ShipStation still gets a success response. The payload is already
      # saved, so it can be replayed.
      # @param payload [WebhookPayload]
      # @param client [ShipStation::Client]
      # @return [Boolean] whether the webhook was handled
      def self.call(payload, client: Client)
        handler = HANDLERS[payload.resource_type]
        unless handler
          Rails.logger.info { "No handler for ShipStation webhook type #{payload.resource_type.inspect}" }
          return false
        end

        handler.call(payload, client:)
        true
      rescue StandardError => e
        Rails.logger.error do
          "Handling ShipStation #{payload.resource_type} webhook (payload ##{payload.id}) failed: " \
            "#{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}"
        end
        false
      end

    end
  end
end
