# Excerpt from test/support/quickbooks_test_helper.rb (Piccolo). Shared for portfolio review; see NOTICE.md.
# Trimmed: report stubs omitted; example records are generic.

# Stubs QB's API and Intuit's token endpoint with WebMock. Responses are built from the quickbooks-ruby models, so they
# parse the same way real ones do.
module QuickbooksTestHelper

  QB_API = "https://#{Quickbooks::Service::BaseService::SANDBOX_DOMAIN}/v3/company/" \
           "#{QuickbooksIntegration::Service::REALM_ID}".freeze
  XML_HEADERS = { 'Content-Type' => 'application/xml' }.freeze

  # QuickbooksOauth refuses to build a client without these
  ENV['INTUIT_OAUTH2_CLIENT_ID'] ||= 'test-client-id'
  ENV['INTUIT_OAUTH2_CLIENT_SECRET'] ||= 'test-client-secret'

  # @return [IntuitAccount] connected, with an access token that hasn't expired
  def create_quickbooks_account(**attributes)
    create(:intuit_account, oauth2_access_token: 'test-access-token', oauth2_refresh_token: 'test-refresh-token',
                            oauth2_access_token_expires_at: 1.hour.from_now,
                            oauth2_refresh_token_expires_at: 100.days.from_now, **attributes)
  end

  #--- RECORDS ---------------------------------------------------------------------------------------------------------

  def qb_customer(id: '58', name: 'Acme Market', email: nil, sales_term_id: nil)
    customer = Quickbooks::Model::Customer.new(id:, display_name: name)
    customer.email_address = email if email
    customer.sales_term_ref = Quickbooks::Model::BaseReference.new(sales_term_id) if sales_term_id
    customer
  end

  def qb_item(id: '23', name: 'SKU-123', price: 10, description: 'Example product')
    Quickbooks::Model::Item.new(id:, name:, unit_price: price, description:)
  end

  def qb_invoice(id: '145', customer_id: '58', sync_token: 0)
    invoice = Quickbooks::Model::Invoice.new(id:, sync_token:)
    invoice.customer_id = customer_id
    invoice
  end

  #--- QB API STUBS ----------------------------------------------------------------------------------------------------

  # Any query for the entity, e.g. stub_qb_query('Customer', qb_customer)
  def stub_qb_query(entity, *records)
    stub_request(:get, "#{QB_API}/query").with(query: hash_including({})) { |request| qb_query_for?(request, entity) }
                                         .to_return(status: 200, body: qb_response(*records), headers: XML_HEADERS)
  end

  # @return [String] the query a request sent to QB, e.g. "select * from Customer where Id = '58' STARTPOSITION 1 ..."
  def qb_query(request)
    Rack::Utils.parse_query(request.uri.query)['query'].to_s
  end

  def qb_query_for?(request, entity)
    qb_query(request).match?(/\Aselect \* from #{entity}\b/i)
  end

  # GET a single record, e.g. stub_qb_fetch('invoice', '145', qb_invoice)
  def stub_qb_fetch(resource, id, record)
    stub_request(:get, "#{QB_API}/#{resource}/#{id}").with(query: hash_including({}))
                                                     .to_return(status: 200, body: qb_entity_response(record),
                                                                headers: XML_HEADERS)
  end

  # POST to create or update, which QB treats as the same endpoint
  # @param responses [Array<Quickbooks::Model::BaseModel, Hash>] returned in order, then the last one repeats. Hashes
  #   are raw WebMock responses, e.g. from qb_error_response
  def stub_qb_save(resource, *responses)
    responses = responses.map do |response|
      response.is_a?(Hash) ? response : { status: 200, body: qb_entity_response(response), headers: XML_HEADERS }
    end
    stub_request(:post, "#{QB_API}/#{resource}").with(query: hash_including({})).to_return(*responses)
  end

  # @param code [String, nil] QB's error code, e.g. '610' for Object Not Found
  def qb_error_response(status:, code: nil, message: 'Request failed', detail: nil)
    body = <<~XML
      <IntuitResponse xmlns="http://schema.intuit.com/finance/v3">
        <Fault type="ValidationFault">
          <Error code="#{code}"><Message>#{message}</Message><Detail>#{detail}</Detail></Error>
        </Fault>
      </IntuitResponse>
    XML
    { status:, body:, headers: XML_HEADERS }
  end

  def qb_response(*records)
    <<~XML
      <IntuitResponse xmlns="http://schema.intuit.com/finance/v3">
        <QueryResponse startPosition="1" maxResults="#{records.size}">#{records.map { |r| r.to_xml.to_s }.join}</QueryResponse>
      </IntuitResponse>
    XML
  end

  def qb_entity_response(record)
    %(<IntuitResponse xmlns="http://schema.intuit.com/finance/v3">#{record.to_xml}</IntuitResponse>)
  end

  # ... aged receivable report stubs omitted ...

  #--- TOKEN STUBS -----------------------------------------------------------------------------------------------------

  def stub_token_refresh(access_token: 'new-access-token', refresh_token: 'new-refresh-token',
                         refresh_expires_in: 8_640_000)
    body = { access_token:, refresh_token:, token_type: 'bearer', expires_in: 3600,
             x_refresh_token_expires_in: refresh_expires_in }
    stub_request(:post, QuickbooksOauth::TOKEN_URL)
      .to_return(status: 200, body: body.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def stub_token_refresh_rejected
    stub_request(:post, QuickbooksOauth::TOKEN_URL)
      .to_return(status: 400, body: { error: 'invalid_grant' }.to_json, headers: { 'Content-Type' => 'application/json' })
  end

end
