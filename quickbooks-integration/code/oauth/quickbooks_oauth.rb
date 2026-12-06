# Excerpt from app/models/concerns/quickbooks_oauth.rb (Piccolo). Shared for portfolio review; see NOTICE.md.
# Included in IntuitAccount, the ActiveRecord model that stores the tokens. Hostnames replaced with placeholders and
# client setup trimmed.

module QuickbooksOauth
  # Module for setting up OAuth2 client/access tokens and making authenticated request to QB's API endpoints.
  # Also handles the initial OAuth2
  extend ActiveSupport::Concern

  SITE = 'https://appcenter.intuit.com/connect/oauth2'
  AUTHORIZE_URL = 'https://appcenter.intuit.com/connect/oauth2'
  TOKEN_URL = 'https://oauth.platform.intuit.com/oauth2/v1/tokens/bearer'

  CALLBACK_URL = 'https://<app-host>/api/quickbooks_callback'

  MAX_AUTH_ATTEMPTS = 2

  # QB won't accept our tokens and refreshing didn't help, so an admin needs to reconnect QuickBooks
  class AuthenticationError < StandardError; end

  RECONNECT_MESSAGE = 'QuickBooks rejected our credentials. An admin needs to reconnect QuickBooks from the admin page.'.freeze

  # Intuit doesn't always send the refresh token lifetime, and it's about 100 days when it doesn't
  # @param token [OAuth2::AccessToken]
  # @return [ActiveSupport::TimeWithZone]
  def self.refresh_token_expiry(token)
    seconds = token.params['x_refresh_token_expires_in'].to_i
    seconds.positive? ? seconds.seconds.from_now : 100.days.from_now
  end

  def require_oauth!
    unless @oauth_client && @oauth_access_token
      setup_oauth
    end
  end

  #== Instance Methods

  # Yields a valid access token, refreshing it first if it's expired or if QB rejects it.
  # A rejected request never reached QB's data, so retrying it after a refresh is safe.
  # @raise [AuthenticationError] if QB still rejects us after refreshing
  def perform_authenticated_request(&blk)
    require_oauth!
    attempts = 0

    begin
      attempts += 1
      refresh_token!(rejected_token: @oauth_access_token.token) unless valid_token?
      blk.call(@oauth_access_token)

    rescue OAuth2::Error, Quickbooks::AuthorizationFailure => e
      Rails.logger.warn "QuickBooks authenticated request failed (attempt #{attempts}): #{e.inspect}"
      raise AuthenticationError, RECONNECT_MESSAGE if attempts >= MAX_AUTH_ATTEMPTS

      refresh_token!(rejected_token: @oauth_access_token.token)
      retry
    end
  end

  # Intuit rotates refresh tokens, so two jobs refreshing at once could save a stale one and force an admin to
  # reconnect. Locking the row (which also reloads it) lets a job pick up a refresh another job just made instead.
  # @param rejected_token [String, nil] the access token that just failed, which shouldn't be reused. Without one the
  #   refresh always happens, e.g. to keep the refresh token from expiring.
  # @raise [AuthenticationError] if Intuit refuses the refresh token
  def refresh_token!(rejected_token: nil)
    require_oauth!

    with_lock do
      @oauth_access_token = create_oauth_access_token
      refreshed_elsewhere = rejected_token && valid_token? && @oauth_access_token.token != rejected_token
      refresh_and_save_token! unless refreshed_elsewhere
    end
  end

  # @return [OAuth2::AccessToken]
  def create_oauth_access_token
    OAuth2::AccessToken.new(@oauth_client, oauth2_access_token,
                            refresh_token: oauth2_refresh_token,
                            expires_at: oauth2_access_token_expires_at&.to_i)
  end

  def valid_token?
    @oauth_access_token && @oauth_access_token.is_a?(OAuth2::AccessToken) && !@oauth_access_token.expired?
  end

  # ... OAuth2 client construction (credentials from ENV) and callback URL helpers omitted ...

  private

  def refresh_and_save_token!
    Rails.logger.info 'Refreshing QuickBooks OAuth token'
    refreshed = @oauth_access_token.refresh!

    update!(
      oauth2_access_token: refreshed.token,
      oauth2_access_token_expires_at: refreshed.expires_at && Time.at(refreshed.expires_at),
      oauth2_refresh_token: refreshed.refresh_token,
      oauth2_refresh_token_expires_at: QuickbooksOauth.refresh_token_expiry(refreshed)
    )
    @oauth_access_token = refreshed
    Rails.logger.info 'QuickBooks OAuth token refreshed and saved'

  rescue OAuth2::Error => e
    Rails.logger.error "QuickBooks token refresh failed: #{e.class}: #{e.message}"
    raise AuthenticationError, RECONNECT_MESSAGE
  end

end
