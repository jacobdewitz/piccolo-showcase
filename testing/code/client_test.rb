# Excerpt from test/integrations/ship_station/client_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

class ShipStation::ClientTest < ActiveSupport::TestCase
  test 'gets an order by id' do
    stub = stub_request(:get, 'https://ssapi.shipstation.com/orders/123')
             .to_return(status: 200, body: { orderId: 123 }.to_json, headers: { 'Content-Type' => 'application/json' })

    assert_equal({ 'orderId' => 123 }, ShipStation::Client.get_order(123))
    assert_requested stub
  end

  test 'returns nil for failed or empty responses' do
    stub_request(:get, 'https://ssapi.shipstation.com/orders/1').to_return(status: 429)
    stub_request(:get, 'https://ssapi.shipstation.com/orders/2').to_return(status: 200, body: '')
    stub_request(:get, 'https://ssapi.shipstation.com/orders/3').to_timeout

    assert_nil ShipStation::Client.get_order(1)
    assert_nil ShipStation::Client.get_order(2)
    assert_nil ShipStation::Client.get_order(3)
    assert_nil ShipStation::Client.get_order(nil)
  end

  test 'lists shipments for an order' do
    stub = stub_request(:get, 'https://ssapi.shipstation.com/shipments?orderId=123')
             .to_return(status: 200, body: { shipments: [] }.to_json, headers: { 'Content-Type' => 'application/json' })

    assert_equal({ 'shipments' => [] }, ShipStation::Client.list_shipments(123))
    assert_requested stub
  end

  test 'follows resource urls on the ShipStation API only' do
    stub = stub_request(:get, 'https://ssapi.shipstation.com/orders?importBatch=abc')
             .to_return(status: 200, body: { orders: [] }.to_json, headers: { 'Content-Type' => 'application/json' })
    evil = stub_request(:any, /evil\.example/)

    assert_equal({ 'orders' => [] }, ShipStation::Client.fetch_resource('https://ssapi.shipstation.com/orders?importBatch=abc'))
    assert_nil ShipStation::Client.fetch_resource('https://evil.example/orders')
    assert_nil ShipStation::Client.fetch_resource('https://ssapi.shipstation.com@evil.example/orders')
    assert_nil ShipStation::Client.fetch_resource('http://ssapi.shipstation.com/orders')
    assert_nil ShipStation::Client.fetch_resource('/orders')
    assert_requested stub
    assert_not_requested evil
  end

  test 'creates orders' do
    order = create :order_for_shipstation
    stub = stub_request(:post, 'https://ssapi.shipstation.com/orders/createorder')
             .with(body: ShipStation::Client.generate_body(order).to_json)
             .to_return(status: 200, body: { orderId: 1 }.to_json, headers: { 'Content-Type' => 'application/json' })

    assert_equal({ 'orderId' => 1 }, ShipStation::Client.create_order(order))
    assert_requested stub
  end
end
