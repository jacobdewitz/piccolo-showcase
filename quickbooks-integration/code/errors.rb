# Excerpt from app/integrations/quickbooks_integration/errors.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Errors

    class Error < StandardError; end

    # QB is throttling us, is down, or the network failed. The same request can be retried later.
    class Transient < Error; end

    # The record doesn't exist in QB, e.g. an invoice that was deleted there
    class NotFound < Error; end

    # Something in Piccolo needs to be fixed by a user first (customer name, pricing scheme, item mapping, etc.)
    class UserFixable < Error; end

    # QB rejected the request for any other reason
    class RequestFailed < Error; end

  end
end
