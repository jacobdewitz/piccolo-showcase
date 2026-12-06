# Excerpt from app/models/dashboards/invalid_widget.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module Dashboards
  # Raised by either side of a widget (the widget or its series) when a definition doesn't
  # validate against Dashboards::Catalog.
  class InvalidWidget < StandardError; end
end
