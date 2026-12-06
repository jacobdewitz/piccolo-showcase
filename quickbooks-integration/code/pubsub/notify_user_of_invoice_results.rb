# Excerpt from app/subscribers/notify_user_of_invoice_results.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Tells the user who sent invoices to QB how it went, on their InvoicesChannel stream.
# Each broadcast is { text:, level:, orders: [] }, where orders are the descriptions of the orders it's about.
# The wording lives in QuickbooksIntegration::SyncStatus.
class NotifyUserOfInvoiceResults

  # most pressing groups first
  GROUP_ORDER = QuickbooksIntegration::SyncStatus.then { |s| [s::FAILED, s::SKIPPED, s::RETRYING, s::SYNCED] }.freeze

  class << self

    # @param result [QuickbooksIntegration::Invoices::CreateInvoice::Result]
    # @param user_id [Integer, nil]
    def single(result:, user_id:)
      user = User.find_by(id: user_id)
      broadcast_groups(user, [result]) if user
    end

    # One broadcast with the counts, then one for each group of orders that ended up the same way
    # @param results [Array<QuickbooksIntegration::Invoices::CreateInvoice::Result>]
    # @param user_id [Integer, nil]
    def batch(results:, user_id:)
      user = User.find_by(id: user_id)
      return unless user

      broadcast(user, text: sync_status.batch_summary(results), level: sync_status::INFO) if results.size > 1
      broadcast_groups(user, results)
    end

    private

    def sync_status
      QuickbooksIntegration::SyncStatus
    end

    def broadcast_groups(user, results)
      results.group_by { |result| sync_status.notification_heading(result) }
             .sort_by { |_heading, group| GROUP_ORDER.index(group.first.status) || GROUP_ORDER.size }
             .each do |heading, group|
               broadcast(user, text: heading, level: sync_status.notification_level(group.first.status),
                               orders: group.map { |result| result.order.to_s })
             end
    end

    # The invoices were already sent by now, so a failed broadcast shouldn't fail the job
    def broadcast(user, text:, level:, orders: [])
      InvoicesChannel.broadcast_to(user, { text:, level:, orders: })
    rescue StandardError => e
      Rails.logger.error "Couldn't broadcast invoice result to user ##{user.id}: #{e.class}: #{e.message}"
    end

  end

end
