# Excerpt from app/integrations/shipstation/adapter/base.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Adapter

    # Wraps a single JSON object from the ShipStation API. Subclasses declare their fields with `field`, so the mapping
    # between our names and ShipStation's keys lives in one place per resource (V2 can declare its own set).
    class Base
      class InvalidPayload < ArgumentError; end

      # V1 sends timestamps without an offset, in Pacific time
      TIME_ZONE = 'Pacific Time (US & Canada)'.freeze

      CASTS = {
        string: ->(value) { value&.to_s },
        integer: ->(value) { ActiveModel::Type::Integer.new.cast(value) },
        decimal: ->(value) { ActiveModel::Type::Decimal.new.cast(value) },
        boolean: ->(value) { ActiveModel::Type::Boolean.new.cast(value) },
        date: ->(value) { ActiveModel::Type::Date.new.cast(value) },
        time: ->(value) { ActiveSupport::TimeZone[TIME_ZONE].parse(value.to_s) if value.present? },
        address: ->(value) { Address.from_ship_station(value) },
        weight: ->(value) { Weight.from_ship_station(value) }
      }.freeze

      # Defines a reader for a value in the payload.
      # @param name [Symbol] the reader's name
      # @param key [String, Array<String>] the payload key, or the path of keys for a nested value
      # @param type [Symbol, nil] one of CASTS, or nil to return the raw value
      def self.field(name, key, type = nil)
        path = Array(key)
        cast = type && CASTS.fetch(type)

        define_method(name) do
          value = raw_data.dig(*path)
          cast ? cast.call(value) : value
        end
      end

      # The key a list response nests its records under, like 'orders' or 'shipments'
      def self.list_key = raise(NotImplementedError)

      # @param data [Hash, nil] a list response, or a single record
      # @return [ShipStation::Adapter::List]
      def self.list(data) = List.new(data, item_class: self, key: list_key)

      attr_reader :raw_data

      # @param data [Hash] a single record's JSON, already parsed
      # @raise [InvalidPayload] when the payload is empty or missing the fields we can't do without
      def initialize(data)
        raise InvalidPayload, "#{self.class.name} expects a Hash, got #{data.class}" unless data.is_a?(Hash)
        raise InvalidPayload, "#{self.class.name} payload is empty" if data.blank?

        @raw_data = data
        validate!
      end

      private

      def validate! = nil

      # @param keys [Array<Symbol>] readers that must return a present value
      def require_fields!(*keys)
        missing = keys.select { |key| public_send(key).blank? }
        return if missing.empty?

        raise InvalidPayload, "#{self.class.name} payload is missing #{missing.to_sentence}"
      end
    end
  end
end
