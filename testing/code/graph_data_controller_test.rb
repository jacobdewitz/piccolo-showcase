# Excerpt from test/controllers/api/graph_data_controller_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

class Api::GraphDataControllerTest < ActionDispatch::IntegrationTest
  JSON_REQUEST_HEADERS = {
    'Accept' => 'application/json',
    'Content-Type' => 'application/json'
  }.freeze

  setup do
    @user = users(:one)
    @batch = create(:batch, date: Date.current - 1.week)
  end

  test 'should require authentication' do
    get api_graph_data_url, params: widget_params(:batches_per_week), headers: JSON_REQUEST_HEADERS
    assert_response :unauthorized
  end

  test 'should return a chartkick data source for an ungrouped widget' do
    sign_in @user
    get api_graph_data_url, params: widget_params(:batches_per_week), headers: JSON_REQUEST_HEADERS
    assert_response :success

    body = JSON.parse(response.body)
    assert_kind_of Hash, body
    assert_equal @batch.date.beginning_of_week(:sunday).to_s, body.keys.find { |key| body[key].positive? }
  end

  test 'should split a grouped widget into one series per group' do
    sign_in @user
    get api_graph_data_url, params: widget_params(:batch_types_per_week), headers: JSON_REQUEST_HEADERS
    assert_response :success

    body = JSON.parse(response.body)
    assert_kind_of Array, body, 'grouped data has to be [{name:, data:}] or chartkick draws one bogus series'
    assert_includes body.map { |series| series['name'] }, @batch.recipe.code
  end

  test 'should reject a model that is not in the catalog' do
    sign_in @user
    get api_graph_data_url,
        params: { model: 'User', chart_type: 'pie_chart' },
        headers: JSON_REQUEST_HEADERS

    assert_response :unprocessable_entity
    assert_match(/unknown model/, JSON.parse(response.body)['errors'].first)
  end

  test 'should reject a grouping that is not in the catalog' do
    sign_in @user
    get api_graph_data_url,
        params: widget_params(:batches_per_week).merge(group_by: 'recipes.code'),
        headers: JSON_REQUEST_HEADERS

    assert_response :unprocessable_entity
    assert_match(/cannot be grouped by/, JSON.parse(response.body)['errors'].first)
  end

  test 'should reject a filter scope that is not in the catalog' do
    sign_in @user
    get api_graph_data_url,
        params: widget_params(:orders_per_week).merge(filters: ['destroy_all']),
        headers: JSON_REQUEST_HEADERS

    assert_response :unprocessable_entity
    assert_match(/cannot be filtered by/, JSON.parse(response.body)['errors'].first)
  end

  private

  def widget_params(key)
    Dashboards::WidgetBuilder.build(key).series.to_params
  end
end
