# Excerpt from app/controllers/api/graph_data_controller.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Serves chart data for the dashboard graph widgets. The range buttons point chartkick at
# this endpoint, which rebuilds the graph's series from the query params and reruns it.
#
# The params are user-controlled, so Dashboards::Series validates every one of them
# against Dashboards::Catalog before anything reaches the database.
class Api::GraphDataController < ApiController

  def show
    render json: Dashboards::WidgetBuilder.from_params(params).chart_data
  rescue Dashboards::InvalidWidget => e
    render json: { errors: [e.message] }, status: :unprocessable_entity
  end

end
