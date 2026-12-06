# Excerpt from app/integrations/quickbooks_integration/builder/invoice.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Builder

    # Directs building an invoice for an order: validates the order, fetches what it needs from QB (the customer and
    # current item prices), and has the adapter fill in the fields.
    class Invoice < Base

      REFRESH_ITEMS_HINT = "If it exists in QuickBooks, click 'Pull product info from quickbooks' on the admin page."

      # @param order [::Order]
      # @param customer_client [Client::Customer]
      # @param item_client [Client::Item]
      # @param invoice [Quickbooks::Model::Invoice, nil] an existing invoice from QB to update; nil builds a new one
      # @param item_ids [Hash{String => String}] QB item name => item id
      def initialize(order:, customer_client:, item_client:, invoice: nil, item_ids: QuickbooksReferenceData.item_ids)
        super()
        @customer_client = customer_client
        @item_client = item_client
        @item_ids = item_ids
        @invoice = Adapter::Invoice.new(order, invoice:, item_ids:)
      end

      # @return [Adapter::Invoice] ready to send to QB
      # @raise [Errors::UserFixable] when something in Piccolo has to be fixed before the invoice can be sent
      def build
        validate!
        set_customer unless @invoice.valid_customer?
        @invoice.set_line_items(fetch_qb_items)
        @invoice
      end

      private

      def validate!
        if @item_ids.blank?
          raise Errors::UserFixable, "Couldn't find Quickbooks reference data. Go to the admin page and click 'Pull product info from quickbooks'"
        end

        raise Errors::UserFixable, 'Need a valid contact to create an invoice' unless @invoice.valid_contact?

        unless @invoice.valid_pricing_scheme?
          raise Errors::UserFixable,
                'Need a pricing scheme or default shipping method type to create an invoice - please enter on the edit page for this contact'
        end

        raise Errors::UserFixable, 'The order has no items to invoice' if @invoice.line_items.empty?

        unmatched = @invoice.unmatched_line_items
        if unmatched.any?
          descriptions = unmatched.map { |line| "#{line} (looked for '#{line.qb_name}')" }.to_sentence
          raise Errors::UserFixable, "Couldn't find a QuickBooks item for #{descriptions}. #{REFRESH_ITEMS_HINT}"
        end

        if @invoice.discount? && @invoice.discount_item_id.blank?
          raise Errors::UserFixable, "Couldn't find the 'discount' item in the QuickBooks reference data. #{REFRESH_ITEMS_HINT}"
        end
      end

      def set_customer
        @invoice.customer = Adapter::Customer.from_qb_data(@customer_client.find_customer)
      end

      # @return [Hash{String => Quickbooks::Model::Item}]
      def fetch_qb_items
        qb_items = @item_client.find_items(@invoice.line_items.map(&:quickbooks_id))

        missing = @invoice.line_items.reject { |line| qb_items.key?(line.quickbooks_id) }
        if missing.any?
          names = missing.map(&:qb_name).uniq.to_sentence
          raise Errors::UserFixable, "QuickBooks no longer has the item(s) #{names}. #{REFRESH_ITEMS_HINT}"
        end

        qb_items
      end

    end
  end
end
