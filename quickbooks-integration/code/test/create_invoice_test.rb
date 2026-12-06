# Excerpt from test/integrations/quickbooks/create_invoice_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

# Runs the whole send against stubbed QB and Intuit endpoints
class CreateInvoiceTest < ActiveSupport::TestCase
  include QuickbooksTestHelper

  CreateInvoice = QuickbooksIntegration::Invoices::CreateInvoice
  SyncStatus = QuickbooksIntegration::SyncStatus

  setup do
    @account = create_quickbooks_account
    @order = create(:order_for_quickbooks)
    create(:order_item, order: @order, recipe: recipes(:B), size: :cases, quantity: 2)

    @customer_query = stub_qb_query('Customer', qb_customer)
    @item_query = stub_qb_query('Item', qb_item)
    @save = stub_qb_save('invoice', qb_invoice(id: '145'))
  end

  def send_invoice(request_id: 'request-1')
    CreateInvoice.call(@order.reload, request_id:)
  end

  test 'creates the invoice and records it on the order' do
    result = send_invoice

    assert result.synced?
    assert_equal :created, result.action
    assert_equal '145', result.invoice_id

    @order.reload
    assert_equal '145', @order.quick_books_invoice_number
    assert_equal SyncStatus::SYNCED, @order.qb_sync_status
    assert_not_nil @order.qb_synced_at
    assert_nil @order.qb_sync_error
    assert_nil @order.qb_sync_started_at, 'claim should be released'
  end

  test 'sends the request id, customer, and items to QB' do
    send_invoice(request_id: 'request-1')

    assert_requested(:post, "#{QB_API}/invoice", query: hash_including('requestid' => 'request-1')) do |request|
      request.body.include?('<CustomerRef>58</CustomerRef>') && request.body.include?('<ItemRef>23</ItemRef>')
    end
  end

  test 'saves the matched QB customer on the contact so the next send can skip searching by name' do
    send_invoice
    assert_equal '58', @order.contact.reload.quickbooks_id.to_s

    WebMock.reset_executed_requests!
    @order.update_columns(quick_books_invoice_number: nil)
    send_invoice
    assert_requested(:get, "#{QB_API}/query", query: hash_including({}), times: 1) do |request|
      qb_query(request).start_with?("select * from Customer where Id = '58'")
    end
  end

  test 'updates the existing invoice with a sparse update, keeping its customer' do
    @order.update_columns(quick_books_invoice_number: '145')
    stub_qb_fetch('invoice', '145', qb_invoice(id: '145', customer_id: '77', sync_token: 3))

    result = send_invoice

    assert result.synced?
    assert_equal :updated, result.action
    assert_not_requested @customer_query
    assert_requested(:post, "#{QB_API}/invoice", query: hash_including({})) do |request|
      request.body.include?('sparse="true"') && request.body.include?('<SyncToken>3</SyncToken>') &&
        request.body.include?('<CustomerRef>77</CustomerRef>')
    end
  end

  test 'makes a new invoice when the old one was deleted in QB' do
    @order.update_columns(quick_books_invoice_number: '99')
    stub_request(:get, "#{QB_API}/invoice/99").with(query: hash_including({}))
                                              .to_return(qb_error_response(status: 400, code: '610',
                                                                           message: 'Object Not Found'))

    result = send_invoice

    assert_equal :created, result.action
    assert_equal '145', @order.reload.quick_books_invoice_number
  end

  test 'marks the order retrying and raises when QB is throttling, keeping the old invoice number' do
    @order.update_columns(quick_books_invoice_number: '145')
    stub_qb_fetch('invoice', '145', qb_invoice(id: '145'))
    stub_request(:post, "#{QB_API}/invoice").with(query: hash_including({}))
                                            .to_return(qb_error_response(status: 429, message: 'Too many requests'))

    error = assert_raises(QuickbooksIntegration::Errors::Transient) { send_invoice }
    assert_match SyncStatus::QB_BUSY, error.message

    @order.reload
    assert_equal SyncStatus::RETRYING, @order.qb_sync_status
    assert_equal error.message, @order.qb_sync_error
    assert_equal '145', @order.quick_books_invoice_number
    assert_nil @order.qb_sync_started_at
  end

  test 'fails with the reason when something has to be fixed in Piccolo, without calling QB' do
    @order.contact.update!(pricing_scheme: :retail)

    result = send_invoice

    assert result.failed?
    assert_match(/pricing scheme/, result.message)
    assert_equal SyncStatus::FAILED, @order.reload.qb_sync_status
    assert_equal result.message, @order.qb_sync_error
    assert_not_requested @save
  end

  test 'skips the order while another send has it claimed' do
    @order.update_columns(qb_sync_started_at: 1.minute.ago, qb_sync_status: SyncStatus::PENDING)

    result = send_invoice

    assert result.skipped?
    assert_equal SyncStatus::ALREADY_SENDING, result.message
    assert_equal SyncStatus::PENDING, @order.reload.qb_sync_status
    assert_not_nil @order.qb_sync_started_at, "shouldn't release another send's claim"
    assert_not_requested @save
  end

  test "takes over a claim left behind by a worker that died" do
    @order.update_columns(qb_sync_started_at: 10.minutes.ago, qb_sync_status: SyncStatus::PENDING)

    assert send_invoice.synced?
  end

  test 'refreshes an expired access token before sending, and saves the new tokens' do
    @account.update!(oauth2_access_token_expires_at: 1.minute.ago)
    refresh = stub_token_refresh

    assert send_invoice.synced?

    assert_requested refresh, times: 1
    assert_requested(:post, "#{QB_API}/invoice", query: hash_including({}),
                     headers: { 'Authorization' => 'Bearer new-access-token' })
    @account.reload
    assert_equal 'new-access-token', @account.oauth2_access_token
    assert_equal 'new-refresh-token', @account.oauth2_refresh_token
  end

  test 'marks the order failed and raises when Intuit rejects the refresh token' do
    @account.update!(oauth2_access_token_expires_at: 1.minute.ago)
    stub_token_refresh_rejected

    assert_raises(QuickbooksOauth::AuthenticationError) { send_invoice }

    @order.reload
    assert_equal SyncStatus::FAILED, @order.qb_sync_status
    assert_equal QuickbooksOauth::RECONNECT_MESSAGE, @order.qb_sync_error
    assert_nil @order.qb_sync_started_at
    assert_not_requested @save
  end

  test 'reports unexpected errors as a failure instead of raising' do
    stub_request(:post, "#{QB_API}/invoice").with(query: hash_including({})).to_return(status: 418)

    result = send_invoice

    assert result.failed?
    assert_match(/\AUnexpected error: /, result.message)
    assert_equal SyncStatus::FAILED, @order.reload.qb_sync_status
  end

end
