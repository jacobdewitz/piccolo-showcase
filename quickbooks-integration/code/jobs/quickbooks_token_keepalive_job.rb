# Excerpt from app/jobs/quickbooks_token_keepalive_job.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Refreshes the QB tokens every night. Intuit's refresh token expires after about 100 days without being used, so this
# keeps it alive through quiet stretches, and finds out QB needs reconnecting before someone tries to send invoices.
class QuickbooksTokenKeepaliveJob < ApplicationJob

  queue_as :quickbooks

  # Intuit can give a refresh token a shorter life, e.g. when the app's access to the company is about to lapse
  EXPIRY_WARNING = 14.days

  retry_on Faraday::TimeoutError, Faraday::ConnectionFailed, wait: :polynomially_longer, attempts: 3

  # Only production emails the admins, since every environment shares the SMTP settings
  def self.email_alerts? = Rails.env.production?

  def perform
    account = QuickbooksIntegration::Service.intuit_account
    account.refresh_token!

    expires_at = account.reload.oauth2_refresh_token_expires_at
    return unless expires_at && expires_at < EXPIRY_WARNING.from_now

    alert_admins("QuickBooks access expires on #{expires_at.to_date.to_fs(:long)}. " \
                   'An admin needs to reconnect QuickBooks from the admin page before then.')
  rescue QuickbooksOauth::AuthenticationError => e
    alert_admins(e.message)
  end

  private

  def alert_admins(reason)
    Rails.logger.warn "QuickBooks connection problem: #{reason}"
    QuickbooksMailer.with(reason:).connection_problem.deliver_later if self.class.email_alerts?
  end

end
