# Excerpt from app/integrations/quickbooks_integration/client/invoice.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Client
    class Invoice < Base

      def create_service
        @service = Service.new(:invoice, intuit_account: @intuit_account)
      end

      # @param id [String, Integer]
      # @return [Quickbooks::Model::Invoice]
      # @raise [Errors::NotFound] if the invoice doesn't exist, e.g. it was deleted in QB
      def find_invoice(id)
        self.class.find_record(@service, id)
      end

      # @param invoice [Adapter::Invoice]
      # @param request_id [String] see Base.create_record
      # @return [Quickbooks::Model::Invoice]
      def create_invoice(invoice, request_id:)
        self.class.create_record(@service, invoice.serialize, request_id:)
      end

      # @param invoice [Adapter::Invoice] built from an invoice fetched from QB, so it has the Id and SyncToken
      # @return [Quickbooks::Model::Invoice]
      def update_invoice(invoice)
        self.class.update_record(@service, invoice.serialize)
      end

    end
  end
end
