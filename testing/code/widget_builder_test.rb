# Excerpt from test/models/dashboards/widget_builder_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

class Dashboards::WidgetBuilderTest < ActiveSupport::TestCase

  test 'builds a graph over an aggregate series by default' do
    widget = Dashboards::WidgetBuilder.build(:batches_per_week)

    assert_instance_of Dashboards::Widget::Graph, widget
    assert_instance_of Dashboards::Series::Aggregate, widget.series
    assert_equal :batches_per_week, widget.key
    assert_equal 'Batch', widget.series.model_name
  end

  test 'builds a list over a records series by default' do
    widget = Dashboards::WidgetBuilder.build(:orders_missing_ship_station)

    assert_instance_of Dashboards::Widget::List, widget
    assert_instance_of Dashboards::Series::Records, widget.series
    assert_equal %i[to_s ship_date ship_station], widget.fields.map(&:method_name)
  end

  test 'a list can take its rows from a presenter section' do
    widget = Dashboards::WidgetBuilder.build(:upcoming_calls)

    assert_equal %i[to_s phone next_call], widget.fields.map(&:method_name)
    assert_equal Dashboards::Widget::List::SECTION_NAME, widget.section.name
  end

  test 'top level series keys are shorthand for the series' do
    widget = Dashboards::WidgetBuilder.build(:batches_per_week, range: :year)

    assert_equal :year, widget.series.range
    assert_equal :group_by_week, widget.series.date_grouping, 'shorthand merges into the catalog series'
  end

  test 'shorthand and nested series overrides mean the same thing' do
    shorthand = Dashboards::WidgetBuilder.build(:orders_per_week, range: :month)
    nested = Dashboards::WidgetBuilder.build(:orders_per_week, series: { range: :month })

    assert_equal shorthand.to_h, nested.to_h
  end

  test 'builds an inline one-off from shorthand alone' do
    widget = Dashboards::WidgetBuilder.build(model: 'Order', chart_type: :pie_chart, group_by: :contact_kind)

    assert_nil widget.key
    assert_equal :contact_kind, widget.series.group_by
  end

  test 'accepts the string keys and values jsonb hands back' do
    widget = Dashboards::WidgetBuilder.build(nil, 'type' => 'list', 'series' => { 'model' => 'Contact', 'filters' => ['next_call_scheduled'], 'sort' => %w[by_next_call asc] },
                                                  'columns' => [%w[to_s show_link], ['phone', 'phone', { 'hide_notes' => true }]])

    assert_instance_of Dashboards::Widget::List, widget
    assert_equal %i[by_next_call asc], [widget.series.sort_scope, widget.series.sort_direction]
    assert_equal({ hide_notes: true }, widget.fields.last.options)
  end

  test 'to_h round trips through the builder' do
    Dashboards::Catalog.widget_keys.each do |key|
      widget = Dashboards::WidgetBuilder.build(key)
      assert_equal widget.to_h, Dashboards::WidgetBuilder.build(nil, **widget.to_h).to_h, "#{key} did not round trip"
    end
  end

  test 'the aggregation travels with the graph params' do
    widget = Dashboards::WidgetBuilder.build(:batch_barrels_per_week)

    assert_equal :barrel_count, widget.series.to_params[:aggregation]
    assert widget.range_buttons.all? { |button| button[:url].include?('aggregation=barrel_count') }
  end

  test 'rejects filters and sorts the catalog does not list for the model' do
    assert_raises(Dashboards::InvalidWidget, match: /cannot be filtered by/) do
      Dashboards::WidgetBuilder.build(:orders_missing_ship_station, filters: %i[destroy_all])
    end
    assert_raises(Dashboards::InvalidWidget, match: /cannot be sorted by/) do
      Dashboards::WidgetBuilder.build(:orders_missing_ship_station, sort: %i[by_contact asc])
    end
  end

  test 'rejects a series that lacks the primitives its widget requires' do
    error = assert_raises(Dashboards::InvalidWidget) do
      Dashboards::WidgetBuilder.build(chart_type: :line_chart, series: { type: :records, model: 'Order' })
    end
    assert_match(/can't draw a records series/, error.message)
  end

  test 'rejects unknown widget and series types, keys, and options' do
    assert_raises(Dashboards::InvalidWidget) { Dashboards::WidgetBuilder.build(:nope) }
    assert_raises(Dashboards::InvalidWidget) { Dashboards::WidgetBuilder.build(:batches_per_week, type: :nope) }
    assert_raises(Dashboards::InvalidWidget) do
      Dashboards::WidgetBuilder.build(:batches_per_week, series: { type: :nope })
    end
    assert_raises(Dashboards::InvalidWidget, match: /unknown list widget option/) do
      Dashboards::WidgetBuilder.build(:upcoming_calls, stacked: true)
    end
  end

  test 'a list needs exactly one of columns or a section' do
    assert_raises(Dashboards::InvalidWidget, match: /columns or a section/) do
      Dashboards::WidgetBuilder.build(:upcoming_calls, columns: [%i[to_s show_link]])
    end
  end

end
