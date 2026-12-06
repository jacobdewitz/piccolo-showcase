# Excerpt from app/integrations/shipstation/webhooks/handler.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Webhooks

    # V1 webhooks only tell us where to look: follow the resource url to ShipStation to get the data, then `handle` it
    class Handler

      def self.call(...) = new(...).call

      # @param webhook [WebhookPayload]
      # @param client [ShipStation::Client]
      def initialize(webhook, client: Client)
        raise ArgumentError, 'Invalid or missing webhook' unless webhook.present? && webhook.resource_url.present?

        @webhook = webhook
        @client = client
      end

      def call
        data = @client.fetch_resource(@webhook.resource_url)

        unless data
          Rails.logger.warn { "#{@webhook.resource_type} webhook handling failed. No data found at resource url" }
          return
        end

        handle(data)
      end

      private

      # @param data [Hash] the parsed response from the resource url
      def handle(data) = raise(NotImplementedError)

    end
  end
end
