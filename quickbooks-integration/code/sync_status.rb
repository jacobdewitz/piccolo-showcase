# Excerpt from app/integrations/quickbooks_integration/sync_status.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration

  # Every status a send to QB can end in, and every message about them, so the names and wording only live here.
  # Orders save all of these except SKIPPED in qb_sync_status, and Invoices::CreateInvoice::Result uses all of them.
  module SyncStatus

    #--- STATUSES ------------------------------------------------------------------------------------------------------

    # claimed and being sent right now
    PENDING = 'pending'.freeze
    # QB was busy or unreachable, and a job will try again
    RETRYING = 'retrying'.freeze
    SYNCED = 'synced'.freeze
    FAILED = 'failed'.freeze
    # another send for the order was already in progress, so nothing about the order changed
    SKIPPED = 'skipped'.freeze

    ORDER_STATUSES = [PENDING, RETRYING, SYNCED, FAILED].freeze
    ALL = [*ORDER_STATUSES, SKIPPED].freeze

    #--- NOTIFICATION LEVELS -------------------------------------------------------------------------------------------

    # how the UI should style a notification
    SUCCESS = 'success'.freeze
    ERROR = 'error'.freeze
    WARNING = 'warning'.freeze
    INFO = 'info'.freeze

    LEVELS = { SYNCED => SUCCESS, FAILED => ERROR, SKIPPED => WARNING, RETRYING => WARNING }.freeze

    #--- REASONS -------------------------------------------------------------------------------------------------------

    QB_BUSY = 'QuickBooks is busy or unreachable right now'.freeze
    # Notification headings are followed by the list of orders they're about, so they work for one order or several
    ALREADY_SENDING = 'Already being sent, please wait before sending again'.freeze
    WILL_RETRY = 'QuickBooks is busy, will retry shortly'.freeze

    class << self

      # @param error [Exception] the network or QB error behind it
      def qb_busy(error)
        "#{QB_BUSY} (#{error.class.name.demodulize})"
      end

      # @param reason [String] the last transient error
      # @param attempts [Integer]
      def gave_up(reason, attempts)
        "#{reason}. Gave up after #{attempts} tries, please try again later"
      end

      # @param error [Exception]
      def unexpected_error(error)
        "Unexpected error: #{error.message}"
      end

      #--- NOTIFICATIONS -----------------------------------------------------------------------------------------------

      # Orders whose results share a heading are notified together, so failures with the same reason (like QB
      # rejecting our credentials) are only explained once
      # @param result [Invoices::CreateInvoice::Result]
      # @return [String]
      def notification_heading(result)
        case result.status
        when SYNCED then "#{result.action.to_s.capitalize} in QuickBooks"
        when SKIPPED then ALREADY_SENDING
        when RETRYING then WILL_RETRY
        else "Failed: #{result.message}"
        end
      end

      # @param status [String]
      # @return [String] one of the notification levels
      def notification_level(status)
        LEVELS.fetch(status, INFO)
      end

      # @param results [Array<Invoices::CreateInvoice::Result>]
      # @return [String]
      def batch_summary(results)
        counts = results.group_by(&:status).transform_values(&:size)
        summary = ["#{counts.fetch(SYNCED, 0)} succeeded"]
        summary << "#{counts[FAILED]} failed" if counts[FAILED]
        summary << "#{counts[SKIPPED]} already being sent" if counts[SKIPPED]
        summary << "#{counts[RETRYING]} will be retried shortly" if counts[RETRYING]
        "Sent #{results.size} invoices: #{summary.join(', ')}."
      end

      #--- ORDER PAGE --------------------------------------------------------------------------------------------------

      # @param status [String, nil] the order's qb_sync_status
      # @param error [String, nil] the order's qb_sync_error
      # @param synced_ago [String, nil] e.g. "5 minutes", from time_ago_in_words
      # @return [String]
      def order_page_text(status, error: nil, synced_ago: nil)
        case status
        when SYNCED then synced_ago ? "Sent #{synced_ago} ago" : 'Sent'
        when PENDING then 'Sending to QuickBooks…'
        when RETRYING then ['Retrying', error].compact_blank.join(': ')
        when FAILED then ['Last send failed', error].compact_blank.join(': ')
        else 'No Data'
        end
      end

    end

  end
end
