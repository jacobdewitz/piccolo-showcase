# Excerpt from app/jobs/create_quickbooks_invoice_job.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

class CreateQuickbooksInvoiceJob < ApplicationJob

  # dedicated QB job queue
  queue_as :quickbooks

  # QB is throttling us or briefly down. Retries keep the same job_id, and so the same request id, which means a create
  # that went through before the error won't be duplicated.
  retry_on QuickbooksIntegration::Errors::Transient, wait: :polynomially_longer, attempts: 5 do |job, error|
    job.give_up(error)
  end

  discard_on ActiveRecord::RecordNotFound

  # @param order_id [Integer]
  # @param user_id [Integer, nil] who to notify about the result
  # @param request_id [String, nil] reuse the request id from an earlier attempt at this send, e.g. from a batch
  # @return [void]
  def perform(order_id, user_id: nil, request_id: nil)
    order = Order.find(order_id)
    result = begin
      QuickbooksIntegration::Invoices::CreateInvoice.call(order, request_id: request_id || job_id)
    rescue QuickbooksOauth::AuthenticationError => e
      QuickbooksIntegration::Invoices::CreateInvoice::Result.new(
        order:, status: QuickbooksIntegration::SyncStatus::FAILED, message: e.message
      )
    end
    publish(result, user_id)
  end

  # Called once retries for a transient error run out
  # @param error [QuickbooksIntegration::Errors::Transient]
  def give_up(error)
    order = Order.find_by(id: arguments.first)
    return unless order

    sync_status = QuickbooksIntegration::SyncStatus
    message = sync_status.gave_up(error.message, executions)
    order.record_qb_sync!(sync_status::FAILED, error: message)
    result = QuickbooksIntegration::Invoices::CreateInvoice::Result.new(order:, status: sync_status::FAILED, message:)
    publish(result, job_options[:user_id])
  end

  private

  def publish(result, user_id)
    Rails.logger.debug { "publishing result: #{result} from the job" }
    ActiveSupport::Notifications.instrument('qb_invoice_result', result:, user_id:)
  end

  def job_options
    arguments.last.is_a?(Hash) ? arguments.last : {}
  end

end
