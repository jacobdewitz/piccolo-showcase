# Excerpt from app/integrations/quickbooks_integration/adapter/customer.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Adapter

    # Wrapper for a QB customer, exposing the fields an invoice needs from it
    class Customer < Base

      attr_reader :id, :email, :sales_term_id

      class << self

        # @param customer [Quickbooks::Model::Customer]
        def from_qb_data(customer)
          new(customer)
        end

      end

      # @param customer [Quickbooks::Model::Customer]
      def initialize(customer)
        @customer = customer
        super()
      end

      def populate_fields
        @id = @customer.id&.to_s
        # TODO: ask them if this should this fall back to contact email?
        @email = @customer.email_address&.address
        @sales_term_id = @customer.sales_term_ref&.value
      end

      def valid_customer?
        @id.present?
      end

    end
  end

end
