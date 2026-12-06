# Excerpt from app/integrations/quickbooks_integration/invoices/batch_invoices.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Invoices

    # Sends invoices for several orders one at a time over a single QB connection. That keeps us under QB's limit on
    # concurrent requests, and tokens only get refreshed once.
    class BatchInvoices

      def self.call(...) = new(...).call

      # Each order's request id is derived from the batch's, so retrying an order later can reuse it
      # @return [String] 32 characters, within QB's 50 character limit
      def self.request_id_for(request_id_prefix, order_id)
        Digest::MD5.hexdigest("#{request_id_prefix}-#{order_id}")
      end

      # @param order_ids [Array<Integer>]
      # @param request_id_prefix [String] keep this the same when retrying the same batch
      def initialize(order_ids:, request_id_prefix: SecureRandom.uuid)
        @orders = ::Order.where(id: order_ids).includes(:contact).order(:id)
        @request_id_prefix = request_id_prefix
      end

      # Stops instead of continuing to hit QB when an error would affect every order: a transient error (usually
      # throttling) marks that order and the rest retrying for the caller to retry later, and QB rejecting our
      # credentials marks them failed, since they all need an admin to reconnect first.
      # @return [Array<CreateInvoice::Result>]
      def call
        intuit_account = Service.intuit_account
        halted = nil # [status, message] for the remaining orders once the batch stops

        @orders.map do |order|
          next halted_result(order, *halted) if halted

          begin
            CreateInvoice.call(order,
                               request_id: self.class.request_id_for(@request_id_prefix, order.id),
                               intuit_account:)
          rescue Errors::Transient => e
            halted = [SyncStatus::RETRYING, e.message]
            halted_result(order, *halted)
          rescue QuickbooksOauth::AuthenticationError => e
            halted = [SyncStatus::FAILED, e.message]
            halted_result(order, *halted)
          end
        end

      rescue QuickbooksOauth::AuthenticationError => e
        @orders.map { |order| halted_result(order, SyncStatus::FAILED, e.message) }
      end

      private

      def halted_result(order, status, message)
        order.record_qb_sync!(status, error: message)
        CreateInvoice::Result.new(order:, status:, message:)
      end

    end
  end
end
