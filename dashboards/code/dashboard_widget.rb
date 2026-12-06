# Excerpt from app/models/dashboard_widget.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# One widget a user has placed on one of their dashboards.
#
# The row is only storage: `config` holds exactly the definition Dashboards::WidgetBuilder
# accepts, so a saved widget and a hardcoded one validate and render through the same
# code. A widget picked from the catalog stores its key plus any overrides; a widget
# built from scratch leaves catalog_key null and stores the whole definition.
class DashboardWidget < ApplicationRecord

  MAX_PER_DASHBOARD = 12
  DEFAULT_DASHBOARD = 'analytics'.freeze

  # The dashboard a user sees before they have saved anything of their own.
  STARTER_WIDGETS = Catalog::WIDGETS.filter_map { |key, val| key unless val[:exclude_from_starters] }.freeze
  # STARTER_WIDGETS = %i[upcoming_calls orders_missing_ship_station batches_per_week batch_types_per_week orders_per_week
  #                      order_customer_kind_per_week order_items_per_recipe_per_week orders_by_customer_kind
  #                      pack_dates_per_week purchases_per_month customer_overdue_balances].freeze

  #--- ASSOCIATIONS ----------------------------------------------------------------------------------------------------
  belongs_to :user

  #--- VALIDATIONS -----------------------------------------------------------------------------------------------------
  validates :dashboard_key, presence: true
  validates :position, inclusion: { in: 1..MAX_PER_DASHBOARD }
  validate :config_builds_a_widget

  #--- SCOPES ----------------------------------------------------------------------------------------------------------

  scope :for_dashboard, ->(dashboard_key = DEFAULT_DASHBOARD) { where(dashboard_key:).order(:position) }

  #--- CLASS METHODS ---------------------------------------------------------------------------------------------------

  # What a dashboard should render: the user's own widgets, or the starter set until
  # they save one. Both kinds are accepted by DashboardsHelper#render_widget.
  # @return [Array<DashboardWidget, Dashboards::Widget::Base>]
  def self.dashboard_for(user, dashboard_key = DEFAULT_DASHBOARD)
    saved = user ? user.dashboard_widgets.for_dashboard(dashboard_key).select(&:to_widget) : []
    return saved if saved.any?

    STARTER_WIDGETS.map { |key| Dashboards::WidgetBuilder.build(key) }
  end

  # Catalog widgets the user has not already placed on this dashboard.
  # @return [Array<Symbol>]
  def self.addable_keys(user, dashboard_key = DEFAULT_DASHBOARD)
    taken = user ? user.dashboard_widgets.for_dashboard(dashboard_key).pluck(:catalog_key) : []
    Dashboards::Catalog.widget_keys - taken.compact.map(&:to_sym)
  end

  # The starter set lives in code until the user first edits their dashboard. Saving it
  # at that point is what makes "remove this one" and "move this one" mean anything.
  def self.materialize_starter_widgets!(user, dashboard_key = DEFAULT_DASHBOARD)
    return if user.dashboard_widgets.for_dashboard(dashboard_key).exists?

    STARTER_WIDGETS.each_with_index do |key, index|
      user.dashboard_widgets.create!(dashboard_key:, position: index + 1, catalog_key: key)
    end
  end

  #--- PUBLIC METHODS --------------------------------------------------------------------------------------------------

  # @return [Dashboards::Widget::Base, nil] nil if the catalog changed out from under a saved row
  def to_widget
    return @to_widget if defined?(@to_widget)

    @to_widget = Dashboards::WidgetBuilder.from_record(self)
  rescue Dashboards::InvalidWidget => e
    Rails.logger.warn "Skipping dashboard widget #{id}: #{e.message}"
    @to_widget = nil
  end

  def label = to_widget&.title || catalog_key.to_s.humanize

  private

  #--- PRIVATE METHODS -------------------------------------------------------------------------------------------------

  def config_builds_a_widget
    Dashboards::WidgetBuilder.from_record(self)
  rescue Dashboards::InvalidWidget => e
    errors.add(:config, e.message)
  end

end
