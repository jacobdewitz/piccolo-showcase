# Excerpt from test/integrations/quickbooks/quickbooks_oauth_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

class QuickbooksOauthTest < ActiveSupport::TestCase
  include QuickbooksTestHelper

  setup do
    @account = create_quickbooks_account
  end

  test 'refreshing saves the rotated tokens and when they expire' do
    stub_token_refresh(refresh_expires_in: 50.days.to_i)

    @account.refresh_token!

    @account.reload
    assert_equal 'new-access-token', @account.oauth2_access_token
    assert_equal 'new-refresh-token', @account.oauth2_refresh_token
    assert_in_delta 1.hour.from_now, @account.oauth2_access_token_expires_at, 1.minute
    assert_in_delta 50.days.from_now, @account.oauth2_refresh_token_expires_at, 1.minute
  end

  test 'a rejected refresh token raises and keeps the old tokens' do
    stub_token_refresh_rejected

    error = assert_raises(QuickbooksOauth::AuthenticationError) { @account.refresh_token! }

    assert_equal QuickbooksOauth::RECONNECT_MESSAGE, error.message
    assert_equal 'test-refresh-token', @account.reload.oauth2_refresh_token
  end

  # Intuit rotates refresh tokens, so refreshing again with the old one could lock us out
  test 'uses a token another process just refreshed instead of refreshing again' do
    stale = IntuitAccount.find(@account.id)
    stale.require_oauth!
    @account.update!(oauth2_access_token: 'refreshed-elsewhere', oauth2_refresh_token: 'rotated-elsewhere')
    refresh = stub_token_refresh

    stale.refresh_token!(rejected_token: 'test-access-token')

    assert_not_requested refresh
    assert_equal 'refreshed-elsewhere', stale.perform_authenticated_request(&:token)
  end

  test 'retries once with a fresh token when QB rejects the access token' do
    refresh = stub_token_refresh
    tokens = []

    result = @account.perform_authenticated_request do |token|
      tokens << token.token
      raise Quickbooks::AuthorizationFailure if tokens.one?

      :sent
    end

    assert_equal :sent, result
    assert_equal %w[test-access-token new-access-token], tokens
    assert_requested refresh, times: 1
  end

  test 'gives up when QB rejects the refreshed token too' do
    stub_token_refresh
    attempts = 0

    assert_raises(QuickbooksOauth::AuthenticationError) do
      @account.perform_authenticated_request do
        attempts += 1
        raise Quickbooks::AuthorizationFailure
      end
    end
    assert_equal QuickbooksOauth::MAX_AUTH_ATTEMPTS, attempts
  end

end
