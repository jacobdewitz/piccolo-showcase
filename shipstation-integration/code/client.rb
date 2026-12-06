# Excerpt from app/integrations/shipstation/client.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation

  # Gateway for handling the underlying API calls and url building.
  # Every method returns the parsed JSON (or nil if the request failed)
  # and leaves it to the service objects to wrap it with the adapters.
  class Client
    include HTTParty

    BASE_URL = 'https://ssapi.shipstation.com'.freeze
    BASE_URL_V2 = 'https://api.shipstation.com'.freeze
    SHIPSTATION_HOST = 'ssapi.shipstation.com'.freeze

    ORDERS_PATH = '/orders'.freeze
    SHIPMENTS_PATH = '/shipments'.freeze
    ORDER_CREATION_PATH = '/orders/createorder'.freeze
    DEFAULT_PAGE_SIZE = 100

    DEFAULT_ORDER_STATUS = 'awaiting_shipment'.freeze
    PICCOLO_NOTE = 'Order created from Piccolo'.freeze

    base_uri BASE_URL
    headers 'Content-Type' => 'application/json'

    # V1 authenticates with basic auth. Other environments never hit the real API (tests use WebMock).
    if Rails.env.production?
      basic_auth Rails.application.credentials.dig(:shipstation, :api_key),
                 Rails.application.credentials.dig(:shipstation, :api_secret)
    end
    # TODO: add API-key header for V2 API

    class << self

      # @param order [Order]
      # @return [Hash, nil] the order ShipStation created
      def create_order(order)
        # run in tests (intercepted by WebMock) and in production
        return if Rails.env.development?

        body = generate_body(order).to_json
        Rails.logger.debug { "Posting order to ShipStation: #{body}" }

        parse(request(:post, ORDER_CREATION_PATH, body:))
      end

      # @param id [String, Integer] ShipStation's orderId
      # @return [Hash, nil]
      def get_order(id)
        return if id.blank?

        parse(request(:get, "#{ORDERS_PATH}/#{id}"))
      end

      # @return [Hash, nil] a page of orders, like { 'orders' => [...], 'page' => 1, 'pages' => 3, ... }
      def list_orders(page: nil, page_size: DEFAULT_PAGE_SIZE)
        parse(request(:get, ORDERS_PATH, query: { pageSize: page_size, page: }.compact))
      end

      # @param order_id [String, Integer] ShipStation's orderId
      # @return [Hash, nil] like { 'shipments' => [...], 'page' => 1, ... }
      def list_shipments(order_id, include_items: false)
        return if order_id.blank?

        query = { orderId: order_id, includeShipmentItems: include_items || nil }.compact
        parse(request(:get, SHIPMENTS_PATH, query:))
      end

      # Follows the resource url from a webhook. These come from outside, so only ever follow urls that point at
      # ShipStation's API: the request is made with our credentials.
      # @param url [String]
      # @return [Hash, nil]
      def fetch_resource(url)
        path = ship_station_resource_path(url)
        return unless path

        parse(request(:get, path))
      end

      # The body for creating an order. Public so tests can match requests against it.
      # @param order [Order]
      # @return [Hash]
      def generate_body(order)
        {
          orderNumber: order.ship_station_order_key,
          orderKey: order.ship_station_order_key,
          shipByDate: order.ship_date,
          orderDate: order.ship_date,
          orderStatus: DEFAULT_ORDER_STATUS, # TODO: should this be dynamic?
          billTo: order.contact.address_for_ship_station,
          shipTo: order.contact.address_for_ship_station,
          internalNotes: internal_notes(order.id)
        }
      end

      private

      # @return [HTTParty::Response, nil] nil if the request couldn't be made at all
      def request(method, path, **options)
        public_send(method, path, **options)
      rescue StandardError => e
        Rails.logger.error { "ShipStation #{method.upcase} #{path} failed: #{e.class}: #{e.message}" }
        nil
      end

      # ShipStation can answer 200 with an empty body, so check for parsed data too
      # @param response [HTTParty::Response, nil]
      # @return [Hash, nil]
      def parse(response)
        return unless response

        unless response.success?
          Rails.logger.warn { "ShipStation responded #{response.code}: #{response.body.to_s.truncate(500)}" }
          return
        end

        data = response.parsed_response
        data = JSON.parse(data) if data.is_a?(String) && data.present?
        return data if data.is_a?(Hash) && data.present?

        Rails.logger.warn { "ShipStation responded without data: #{response.body.to_s.truncate(500)}" }
        nil
      rescue JSON::ParserError
        Rails.logger.warn { "Couldn't parse ShipStation response: #{response.body.to_s.truncate(500)}" }
        nil
      end

      def internal_notes(id)
        "#{PICCOLO_NOTE}—see https://<app-host>/orders/#{id}"
      end

      # Returns a relative path so HTTParty can't be redirected to another host via an absolute URL
      # @param url [String, nil]
      # @return [String, nil]
      def ship_station_resource_path(url)
        uri = URI.parse(url.to_s)
        unless uri.is_a?(URI::HTTPS) && uri.host == SHIPSTATION_HOST && uri.userinfo.nil? && uri.port == 443
          Rails.logger.warn "Ignoring ShipStation webhook resource_url with unexpected host: #{url.inspect}"
          return
        end

        [uri.path.presence || '/', uri.query].compact.join('?')
      rescue URI::InvalidURIError
        Rails.logger.warn "Ignoring malformed ShipStation webhook resource_url: #{url.inspect}"
        nil
      end
    end
  end
end
