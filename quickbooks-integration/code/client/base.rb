# Excerpt from app/integrations/quickbooks_integration/client/base.rb (Piccolo). Shared for portfolio review; see NOTICE.md.
# Trimmed: report helpers and query-string escaping are omitted.

module QuickbooksIntegration
  module Client
    class Base

      TRANSIENT_ERRORS = [Quickbooks::TooManyRequests, Quickbooks::ThrottleExceeded, Quickbooks::ServiceUnavailable,
                          Net::OpenTimeout, Net::ReadTimeout, Faraday::TimeoutError, Faraday::ConnectionFailed].freeze

      # QB error codes (https://developer.intuit.com/app/developer/qbo/docs/develop/troubleshooting/error-codes)
      OBJECT_NOT_FOUND_CODE = '610'
      # The record was edited in QB after we fetched it, so our SyncToken is out of date. Re-fetching fixes it.
      STALE_OBJECT_CODE = '5010'

      # Underlying api request methods for subclasses to use
      class << self

        # Translates QB and network exceptions into QuickbooksIntegration::Errors. Requests are never retried here:
        # retrying immediately makes throttling worse, and a retried create could make a duplicate.
        # QuickbooksOauth::AuthenticationError passes through untouched.
        def handle_errors(description = nil)
          yield

        rescue *TRANSIENT_ERRORS => e
          log_failure(description, e)
          raise Errors::Transient, SyncStatus.qb_busy(e)

        rescue Quickbooks::NotFound => e
          log_failure(description, e)
          raise Errors::NotFound, 'QuickBooks could not find that record'

        rescue Quickbooks::IntuitRequestException => e
          log_failure(description, e)
          message = [e.message, e.detail].compact_blank.uniq.join(' - ')
          case e.code.to_s
          when OBJECT_NOT_FOUND_CODE then raise Errors::NotFound, message
          when STALE_OBJECT_CODE then raise Errors::Transient, message
          else raise Errors::RequestFailed, message
          end

        rescue Quickbooks::Forbidden, Quickbooks::InvalidModelException, Quickbooks::RequestTooLarge => e
          log_failure(description, e)
          raise Errors::RequestFailed, e.message
        end

        # @param service [QuickbooksIntegration::Service]
        # @param record [Quickbooks::Model::BaseModel] must include the Id and SyncToken from QB
        # @param sparse [Boolean] sparse updates leave out fields untouched in QB, including ones the gem doesn't model
        # @return [Quickbooks::Model::BaseModel]
        def update_record(service, record, sparse: true)
          handle_errors("updating #{record.class.name.demodulize} #{record.id}") do
            saved = service.make_request { |update_service| update_service.update(record, sparse:) }
            saved || raise(Errors::RequestFailed, 'QuickBooks did not return the updated record')
          end
        end

        # @param service [QuickbooksIntegration::Service]
        # @param id [String, Integer] the id of the record
        # @return [Quickbooks::Model::BaseModel]
        # @raise [Errors::NotFound]
        def find_record(service, id)
          handle_errors("finding record #{id}") do
            record = service.make_request { |find_service| find_service.fetch_by_id(id) }
            record || raise(Errors::NotFound, "QuickBooks could not find record #{id}")
          end
        end

        # @param service [QuickbooksIntegration::Service]
        # @param record [Quickbooks::Model::BaseModel]
        # @param request_id [String, nil] QB returns the original record instead of creating another one when it sees
        #   the same request id again, so a create that timed out can be retried safely. Max 50 characters.
        # @return [Quickbooks::Model::BaseModel]
        def create_record(service, record, request_id: nil)
          query = request_id ? { 'requestid' => request_id } : {}
          handle_errors("creating #{record.class.name.demodulize}") do
            saved = service.make_request { |creation_service| creation_service.create(record, query:) }
            saved || raise(Errors::RequestFailed, 'QuickBooks did not return the created record')
          end
        end

        # Pass the service in and use it to make a query of QB data
        # @param service [QuickbooksIntegration::Service]
        # @param query_string [String]
        # @param per_page [Integer]
        # @return [Quickbooks::Collection]
        def make_query(service, query_string, per_page: 50)
          handle_errors(query_string) do
            service.make_request { |query_service| query_service.query(query_string, per_page:) }
          end
        end

        # Like make_query, but follows QB's pagination and returns every matching record
        # @param service [QuickbooksIntegration::Service]
        # @param query_string [String]
        # @return [Array<Quickbooks::Model::BaseModel>]
        def fetch_all(service, query_string, per_page: 1000)
          handle_errors(query_string) do
            service.make_request { |query_service| query_service.all(query_string, per_page:) }
          end
        end

        # ... report helpers (aged receivables, etc.) omitted ...

        private

        def log_failure(description, error)
          Rails.logger.warn "Quickbooks request #{description} failed with #{error.class}: #{error.message}"
        end

      end

      # @param intuit_account [IntuitAccount, nil] pass one in to share its tokens across several clients
      def initialize(*, intuit_account: nil)
        @intuit_account = intuit_account
        create_service

        raise 'No service created' unless @service.present?
      end

      # Force each subclass to build their own
      def create_service
        raise NotImplementedError
      end

      # Query QB with this client's service
      # @param query_string [String]
      # @return [Quickbooks::Collection]
      def query(query_string, per_page: 50)
        self.class.make_query(@service, query_string, per_page:)
      end

      # ... query-string construction and escaping helpers omitted ...

    end
  end
end
