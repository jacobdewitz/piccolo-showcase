# Excerpt from app/integrations/quickbooks_integration/invoices/create_invoice.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Invoices

    # \Service Object to create or update the QB invoice for an order, and record the outcome on the order.
    # Also acts to direct the invoice builder
    class CreateInvoice

      def self.call(...) = new(...).call

      # @!attribute status [String] one of SyncStatus::ALL, with a predicate for each (synced?, retrying?, etc.)
      # @!attribute action [Symbol, nil] :created or :updated when synced
      Result = Data.define(:order, :status, :action, :invoice_id, :message) do
        def initialize(order:, status:, action: nil, invoice_id: nil, message: nil) = super

        # add predicate methods for each sync state
        SyncStatus::ALL.each do |sync_status|
          define_method(:"#{sync_status}?") { status == sync_status }
        end
      end

      # A claim older than this was left behind by a worker that died mid-request
      STALE_CLAIM_AFTER = 5.minutes

      # @param order [::Order]
      # @param request_id [String] keep this the same when retrying the same send. If an earlier attempt's create went
      #   through but the response was lost, QB returns that invoice instead of making a duplicate. Max 50 characters.
      # @param intuit_account [IntuitAccount, nil] share one across a batch so tokens are only refreshed once
      def initialize(order, request_id: SecureRandom.uuid, intuit_account: nil)
        @order = order
        @request_id = request_id
        @intuit_account = intuit_account
      end

      # Errors that would affect every other order too are recorded on the order, then raised for the caller to decide on
      # @return [Result]
      # @raise [Errors::Transient] when QB is throttling or unreachable, so the caller can retry with the same request_id
      # @raise [QuickbooksOauth::AuthenticationError] when QB rejects our credentials and an admin needs to reconnect
      def call
        return result(SyncStatus::SKIPPED, message: SyncStatus::ALREADY_SENDING) unless claim_order

        begin
          saved_invoice, action = push_invoice
          @order.update_columns(quick_books_invoice_number: saved_invoice.id)
          @order.record_qb_sync!(SyncStatus::SYNCED)
          save_customer_id(saved_invoice)
          result(SyncStatus::SYNCED, action:, invoice_id: saved_invoice.id)

        rescue Errors::Transient => e
          @order.record_qb_sync!(SyncStatus::RETRYING, error: e.message)
          raise e

        rescue QuickbooksOauth::AuthenticationError => e
          @order.record_qb_sync!(SyncStatus::FAILED, error: e.message)
          raise e

        rescue Errors::Error => e
          # catches any of our self-defined QB-Integration errors (this is their parent class)
          failure(e.message)

        rescue StandardError => e
          Rails.logger.error "Unexpected error sending order ##{@order.id} to QB: #{e.full_message(highlight: false)}"
          Rails.error.report(e, context: { order_id: @order.id })
          failure(SyncStatus.unexpected_error(e))

        ensure
          release_claim
        end
      end

      private

      # @return [Array(Quickbooks::Model::Invoice, Symbol)] the saved invoice and whether it was :created or :updated
      def push_invoice
        existing_invoice = find_existing_invoice

        # with an existing invoice it will update it, otherwise it will create a brand new one
        invoice = Builder::Invoice.new(
          order: @order,
          invoice: existing_invoice,
          customer_client: Client::Customer.new(@order.contact, intuit_account:),
          item_client: Client::Item.new(intuit_account:)
        ).build

        if invoice.new_record?
          [invoice_client.create_invoice(invoice, request_id: @request_id), :created]
        else
          [invoice_client.update_invoice(invoice), :updated]
        end
      end

      # If the invoice was deleted in QB we make a new one. The old number stays on the order until the new invoice is
      # saved, so failing partway through doesn't lose track of it.
      # @return [Quickbooks::Model::Invoice, nil]
      def find_existing_invoice
        return unless @order.quickbooks?

        invoice_client.find_invoice(@order.quick_books_invoice_number)
      rescue Errors::NotFound
        Rails.logger.info "QB invoice #{@order.quick_books_invoice_number} for order ##{@order.id} no longer exists, making a new one"
        nil
      end

      # Atomically mark the order as being sent, so two sends can't race each other
      # @return [Boolean] false if another send is already in progress
      def claim_order
        claimed = ::Order.where(id: @order.id)
                         .where('qb_sync_started_at IS NULL OR qb_sync_started_at < ?', STALE_CLAIM_AFTER.ago)
                         .update_all(qb_sync_started_at: Time.current, qb_sync_status: SyncStatus::PENDING,
                                     qb_sync_error: nil)
        claimed == 1
      end

      def release_claim
        @order.update_columns(qb_sync_started_at: nil)
      end

      # Remember which QB customer matched, so later invoices for this contact can skip searching by name
      # @param saved_invoice [Quickbooks::Model::Invoice]
      def save_customer_id(saved_invoice)
        customer_id = saved_invoice.customer_ref&.value
        contact = @order.contact
        return if customer_id.blank? || contact.nil? || contact.quickbooks_id.to_s == customer_id

        contact.update_columns(quickbooks_id: customer_id)
      end

      def failure(message)
        @order.record_qb_sync!(SyncStatus::FAILED, error: message)
        result(SyncStatus::FAILED, message:)
      end

      def result(status, action: nil, invoice_id: nil, message: nil)
        Result.new(order: @order, status:, action:, invoice_id:, message:)
      end

      def invoice_client
        @invoice_client ||= Client::Invoice.new(intuit_account:)
      end

      def intuit_account
        @intuit_account ||= Service.intuit_account
      end

    end
  end

end
