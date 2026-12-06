# Excerpt from app/integrations/shipstation/adapter/order.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ShipStation
  module Adapter

    # Docs: https://www.shipstation.com/docs/api/orders/get-order/

    # Adapter for ShipStation's order data that we retrieve from their API. Controllers and Models use this so
    # they don't have to care about the minutiae of keys and nested data or changes in the API spec
    class Order < Base
      SHIPPED_STATUS = 'shipped'.freeze
      CANCELLED_STATUS = 'cancelled'.freeze

      # constants for accessing fields internally
      ORDER_ITEMS_KEY = 'items'
      SHIP_DATE_KEY = 'shipDate'

      # key for accessing orders from a returned list
      def self.list_key = 'orders'

      # Field readers for external access
      field :ship_station_order_id, 'orderId', :string
      field :order_number, 'orderNumber', :string
      field :order_key, 'orderKey', :string
      field :order_status, 'orderStatus', :string
      field :ordered_at, 'orderDate', :time
      field :created_at, 'createDate', :time
      field :modified_at, 'modifyDate', :time
      field :paid_at, 'paymentDate', :time
      field :ship_by_date, 'shipByDate', :date
      field :hold_until_date, 'holdUntilDate', :date

      field :customer_id, 'customerId', :string
      field :customer_username, 'customerUsername', :string
      field :customer_email, 'customerEmail', :string
      field :ship_to, 'shipTo', :address
      field :bill_to, 'billTo', :address

      field :order_total, 'orderTotal', :decimal
      field :amount_paid, 'amountPaid', :decimal
      field :tax_amount, 'taxAmount', :decimal
      field :shipping_amount, 'shippingAmount', :decimal
      field :payment_method, 'paymentMethod', :string

      field :customer_notes, 'customerNotes', :string
      field :internal_notes, 'internalNotes', :string
      field :gift?, 'gift', :boolean
      field :gift_message, 'giftMessage', :string

      field :requested_shipping_service, 'requestedShippingService', :string
      field :carrier_code, 'carrierCode', :string
      field :service_code, 'serviceCode', :string
      field :package_code, 'packageCode', :string
      field :confirmation, 'confirmation', :string
      field :weight, 'weight', :weight
      field :dimensions, 'dimensions'
      field :insurance_options, 'insuranceOptions'
      field :international_options, 'internationalOptions'

      field :store_id, %w[advancedOptions storeId], :string
      field :warehouse_id, %w[advancedOptions warehouseId], :string
      field :source, %w[advancedOptions source], :string
      field :merged_or_split?, %w[advancedOptions mergedOrSplit], :boolean
      field :merged_ids, %w[advancedOptions mergedIds]
      field :parent_id, %w[advancedOptions parentId], :string
      field :custom_field1, %w[advancedOptions customField1], :string
      field :custom_field2, %w[advancedOptions customField2], :string
      field :custom_field3, %w[advancedOptions customField3], :string

      field :tag_ids, 'tagIds'
      field :user_id, 'userId', :string
      field :externally_fulfilled?, 'externallyFulfilled', :boolean
      field :externally_fulfilled_by, 'externallyFulfilledBy', :string

      # The date the order shipped, or is supposed to
      # @return [Date, nil]
      def ship_date
        CASTS[:date].call(raw_data[SHIP_DATE_KEY]) || ship_by_date || ordered_at&.to_date
      end

      def shipped? = order_status == SHIPPED_STATUS

      def cancelled? = order_status == CANCELLED_STATUS

      # V1 marks an order shipped as soon as a label is created for it
      alias label_printed? shipped?

      def shipping_address_name = ship_to.name

      # The shipping address with any blanks filled in from the billing address
      # @return [ShipStation::Adapter::Address]
      def address = ship_to.fill_in(bill_to)

      def customer_name = address.name

      def phone = address.phone

      # Whether we pushed this order to ShipStation, rather than it coming from a store like WooCommerce
      def created_from_piccolo?
        internal_notes.to_s.downcase.include?(Client::PICCOLO_NOTE.downcase)
      end

      # @return [Array<ShipStation::Adapter::OrderItem>]
      def items
        @items ||= Array(raw_data[ORDER_ITEMS_KEY]).filter_map do |item|
          OrderItem.new(item)
        rescue InvalidPayload
          nil
        end
      end

      def order_items? = items.present?

      private

      def validate! = require_fields!(:ship_station_order_id)
    end
  end
end
