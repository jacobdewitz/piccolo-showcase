# Excerpt from app/jobs/batch_quickbooks_invoices_job.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

class BatchQuickbooksInvoicesJob < ApplicationJob

  queue_as :quickbooks

  # Orders QB throttled get retried on their own, spaced out so they don't all hit QB at once
  # QB throttles requests after 500 within a rolling 60-second window.
  # We're only doing 1 order at a time so 15 seconds should be more than enough to start up again
  RETRY_DELAY = 15.seconds
  RETRY_SPACING = 5.seconds

  # @param order_ids [Array<Integer>]
  # @param user_id [Integer, nil] who to notify about the results
  # @return [void]
  def perform(order_ids, user_id: nil)
    results = QuickbooksIntegration::Invoices::BatchInvoices.call(order_ids:, request_id_prefix: job_id)
    Rails.logger.debug { "batch invoice service object results: #{results}" }

    # only orders with a retry status are re-queued (in individual jobs with a staggered delay)
    results.select(&:retrying?).each_with_index do |result, index|
      request_id = QuickbooksIntegration::Invoices::BatchInvoices.request_id_for(job_id, result.order.id)
      CreateQuickbooksInvoiceJob.set(wait: RETRY_DELAY + (index * RETRY_SPACING))
                                .perform_later(result.order.id, user_id:, request_id:)
    end

    ActiveSupport::Notifications.instrument('qb_invoice_batch_result', results:, user_id:)
  end

end
