# Excerpt from test/integrations/quickbooks/batch_invoices_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

class BatchInvoicesTest < ActiveSupport::TestCase
  include QuickbooksTestHelper

  BatchInvoices = QuickbooksIntegration::Invoices::BatchInvoices
  SyncStatus = QuickbooksIntegration::SyncStatus

  setup do
    @account = create_quickbooks_account
    @orders = Array.new(3) do
      create(:order_for_quickbooks).tap do |order|
        create(:order_item, order:, recipe: recipes(:B), size: :cases, quantity: 1)
      end
    end
    stub_qb_query('Customer', qb_customer)
    stub_qb_query('Item', qb_item)
  end

  def send_batch
    BatchInvoices.call(order_ids: @orders.map(&:id), request_id_prefix: 'batch-1')
  end

  test 'sends every order, each with a request id derived from the batch' do
    stub_qb_save('invoice', qb_invoice(id: '1'), qb_invoice(id: '2'), qb_invoice(id: '3'))

    results = send_batch

    assert results.all?(&:synced?)
    assert_equal %w[1 2 3], @orders.map { |order| order.reload.quick_books_invoice_number }
    @orders.each do |order|
      request_id = BatchInvoices.request_id_for('batch-1', order.id)
      assert_requested :post, "#{QB_API}/invoice", query: hash_including('requestid' => request_id)
    end
  end

  test 'stops at throttling and marks the rest retrying without sending them' do
    stub_qb_save('invoice', qb_invoice(id: '1'), qb_error_response(status: 429, message: 'Too many requests'))

    results = send_batch

    assert_equal [SyncStatus::SYNCED, SyncStatus::RETRYING, SyncStatus::RETRYING], results.map(&:status)
    assert_requested :post, "#{QB_API}/invoice", query: hash_including({}), times: 2
    last = @orders.last.reload
    assert_equal SyncStatus::RETRYING, last.qb_sync_status
    assert_match SyncStatus::QB_BUSY, last.qb_sync_error
  end

  test 'stops after one rejected token refresh and fails every order with the reconnect message' do
    @account.update!(oauth2_access_token_expires_at: 1.minute.ago)
    refresh = stub_token_refresh_rejected
    save = stub_qb_save('invoice', qb_invoice)

    results = send_batch

    assert results.all?(&:failed?)
    assert(results.all? { |result| result.message == QuickbooksOauth::RECONNECT_MESSAGE })
    assert_equal [SyncStatus::FAILED], @orders.map { |order| order.reload.qb_sync_status }.uniq
    assert_requested refresh, times: 1
    assert_not_requested save
  end

  test 'fails every order when QB was never connected' do
    @account.destroy!

    results = send_batch

    assert(results.all? { |result| result.failed? && result.message == QuickbooksOauth::RECONNECT_MESSAGE })
    assert_equal [QuickbooksOauth::RECONNECT_MESSAGE], @orders.map { |order| order.reload.qb_sync_error }.uniq
  end

end
