# Excerpt from app/integrations/shipstation/adapter/list.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Adapter

    # A page of records from a V1 list endpoint, like { "orders": [...], "total": 1, "page": 1, "pages": 1 }.
    # Webhook resource urls return this same shape.
    class List
      include Enumerable

      attr_reader :raw_data

      # @param data [Hash, nil] the list response. A single record (without the list key) is treated as a list of one.
      # @param item_class [Class<ShipStation::Adapter::Base>]
      # @param key [String] the key the records are nested under
      def initialize(data, item_class:, key:)
        @raw_data = data || {}
        raise Base::InvalidPayload, "List expects a Hash, got #{data.class}" unless @raw_data.is_a?(Hash)

        @item_class = item_class
        @key = key
      end

      def each(&) = items.each(&)

      def size = items.size

      def empty? = items.empty?

      def total = raw_data.fetch('total', size).to_i

      def page = raw_data.fetch('page', 1).to_i

      def pages = raw_data.fetch('pages', 1).to_i

      def last_page? = page >= pages

      private

      # Records that are missing required fields are skipped so one bad record doesn't sink the whole page
      def items
        @items ||= records.filter_map do |record|
          @item_class.new(record)
        rescue Base::InvalidPayload => e
          Rails.logger.warn { "Skipping ShipStation record: #{e.message}" }
          nil
        end
      end

      def records
        return Array(raw_data[@key]) if raw_data.key?(@key)
        return [] if raw_data.blank?

        [raw_data]
      end
    end
  end
end
