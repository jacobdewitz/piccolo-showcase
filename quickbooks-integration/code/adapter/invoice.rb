# Excerpt from app/integrations/quickbooks_integration/adapter/invoice.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Adapter

    # Our own internal representation of a quickbooks invoice. Mostly used to take order data and serialize it for
    # QB's API. But also a way to pass around an object that holds all the pieces of an invoice, since we don't have
    # an AR model for it (and don't want one since it's virtually all duplicated data from orders/contacts).
    # It takes our order/contact data to build and validate relevant fields, and exposes them for other classes to use.
    class Invoice < Base

      #--- CONSTANTS ---------------------------------------------------------

      # The production company's QB id for the default sales terms (Net 30)
      DEFAULT_SALES_TERMS_ID_STRING = '<net-30-terms-id>'

      #--- FIELD READERS ---------------------------------------------------------

      # TODO: this is a kind of two-way adapter, so add ones for QB => Piccolo
      #   for when we query and can wrap the result and use it in the app.
      #   Maybe especially for dashboards and widgets?

      # @return [Adapter::Invoice::Order]
      attr_reader :order

      delegate :contact, :pricing_scheme, :line_items, :discount?, to: :order

      def customer_ref
        @invoice.customer_ref
      end

      def invoice_id
        @invoice.id
      end

      # Whether this will create a new invoice in QB rather than update one
      def new_record?
        @invoice.id.blank?
      end

      def transaction_date
        @invoice.txn_date
      end

      def billing_address
        @invoice.billing_address
      end

      def raw_invoice
        @invoice
      end

      # what the service will send to QB
      # @return [Quickbooks::Model::Invoice]
      def serialize
        @invoice
      end

      #--- SETUP --------------------------------------------------------------------------------

      # @param order [::Order]
      # @param invoice [Quickbooks::Model::Invoice, nil] an invoice fetched from QB to update, or nil for a new one
      # @param item_ids [Hash{String => String}] QB item name => item id
      def initialize(order, invoice: nil, item_ids: QuickbooksReferenceData.item_ids)
        # keep a reference to the raw(ish) invoice (the quickbooks gem is also an adapter)
        @invoice = invoice || Quickbooks::Model::Invoice.new

        raise ArgumentError, 'Invalid invoice' unless @invoice.is_a? Quickbooks::Model::Invoice

        @item_ids = item_ids
        @order = Order.new(order, item_ids:)
        super()
      end

      # The order is the source of truth, so its values overwrite whatever the existing invoice had
      def populate_fields
        @invoice.txn_date = @order.date
      end

      #--- SETTING FIELDS --------------------------------------------------

      # Sets customer_ref, which QB requires, plus the fields that come from the customer
      # @param customer [Adapter::Customer]
      def customer=(customer)
        @invoice.customer_id = customer.id
        @invoice.billing_email_address = customer.email if customer.email.present?
        @invoice.sales_term_ref = sales_terms_for(customer) if @invoice.sales_term_ref.blank?
      end

      # Replaces all line items with the order's, plus a discount line if the order has one
      # @param qb_items [Hash{String => Quickbooks::Model::Item}] keyed by item id, for prices and descriptions
      def set_line_items(qb_items)
        lines = line_items.map { |line| sales_line_item(line, qb_items.fetch(line.quickbooks_id)) }
        lines << discount_line_item if discount?
        @invoice.line_items = lines
      end

      def discount_item_id
        @item_ids[DISCOUNT_ITEM_KEY]
      end

      #--- VALIDATIONS --------------------------------------------------------------------------------------------

      # These are all mostly going to be used by the builder

      def valid_contact?
        contact.present?
      end

      def valid_pricing_scheme?
        pricing_scheme.present? && PRICING_SCHEMES_TO_QB_VARIANTS.key?(pricing_scheme)
      end

      # Only valid with an ID, otherwise QB can't tell who the invoice is for
      def valid_customer?
        customer_ref&.value.present?
      end

      # line items we couldn't find a QB item for
      # @return [Array<Adapter::Invoice::OrderItem>]
      def unmatched_line_items
        line_items.reject(&:quickbooks_id)
      end

      private

      # @param customer [Adapter::Customer]
      # @return [Quickbooks::Model::BaseReference, nil]
      def sales_terms_for(customer)
        value = customer.sales_term_id
        # the sandbox company doesn't have the production terms
        value ||= DEFAULT_SALES_TERMS_ID_STRING if Rails.env.production?
        Quickbooks::Model::BaseReference.new(value) if value
      end

      # @param line [Adapter::Invoice::OrderItem]
      # @param qb_item [Quickbooks::Model::Item]
      # @return [Quickbooks::Model::InvoiceLineItem]
      def sales_line_item(line, qb_item)
        line_item = Quickbooks::Model::InvoiceLineItem.new
        line_item.amount = (qb_item.unit_price.to_f * line.quantity).round(7)
        line_item.description = qb_item.description
        line_item.sales_item! do |detail|
          detail.unit_price = qb_item.unit_price
          detail.quantity = line.quantity
          detail.item_id = qb_item.id
        end
        line_item
      end

      # returns a discount "line item" which is how you add a discount
      # @return [Quickbooks::Model::InvoiceLineItem]
      def discount_line_item
        line_item = Quickbooks::Model::InvoiceLineItem.new
        line_item.discount_item! do |detail|
          detail.discount_percent = @order.discount_percent
          detail.discount_id = discount_item_id
          detail.percent_based = true
        end
        line_item
      end

    end
  end
end
