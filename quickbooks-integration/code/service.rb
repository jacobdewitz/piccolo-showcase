# Excerpt from app/integrations/quickbooks_integration/service.rb (Piccolo). Shared for portfolio review; see NOTICE.md.
# Account ids replaced with placeholders.

module QuickbooksIntegration

  # Handles building the Service from the Quickbooks gem and calling the
  # OAuth2 client and access token methods while performing an authenticated request to QB
  class Service

    REALM_ID = if Rails.env.production?
                 # The company's QuickBooks account ID
                 ENV['QUICKBOOKS_REALM_ID'].presence || Rails.application.credentials.dig(:quickbooks, :realm_id)
               else
                 '<sandbox-realm-id>'
               end

    # @return [IntuitAccount]
    # @raise [QuickbooksOauth::AuthenticationError] if QuickBooks has never been connected for this company
    def self.intuit_account
      IntuitAccount.find_by(realm_id: REALM_ID) || raise(QuickbooksOauth::AuthenticationError, QuickbooksOauth::RECONNECT_MESSAGE)
    end

    # @param service_type [Symbol] the type of QB service to build (i.e. Invoice, Item, Customer, etc.)
    # @param intuit_account [IntuitAccount, nil] share one across services so tokens are only refreshed once
    def initialize(service_type, intuit_account: nil)
      @service_type = service_type
      @intuit_account = intuit_account || self.class.intuit_account
    end

    # Make an authenticated request to QB with OAuth2 and quickbooks-ruby gem
    # Yields the underlying service to the block for making queries
    # Passing a block allows the QuickbooksOauth module to wrap the request in logic for dealing with oauth failures and retries
    #   Service.new(type).make_request do |query_service|
    #     query_service.query(query_string, per_page:)
    #   end
    def make_request(&blk)
      @intuit_account.perform_authenticated_request do |access_token|
        service = make_service access_token, @service_type
        blk.call(service)
      end
    end

    private

    # Make services for querying, creating, and updating things in QB
    # @param access_token [OAuth2::AccessToken]
    # @param type [Symbol]
    # @return [Quickbooks::Service]
    def make_service(access_token, type)
      service = case type
                when :customer
                  Quickbooks::Service::Customer.new
                when :invoice
                  Quickbooks::Service::Invoice.new
                when :item
                  Quickbooks::Service::Item.new
                when :account
                  Quickbooks::Service::Account.new
                when :reports
                  Quickbooks::Service::Reports.new
                else
                  # default to invoice
                  Quickbooks::Service::Invoice.new
                end
      service.company_id = @intuit_account.realm_id
      service.access_token = access_token
      service
    end

  end

end
