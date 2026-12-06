# Excerpt from config/initializers/event_subscribers.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Central list of all subscribers and what they do

# Results of sending invoices to QuickBooks, from CreateQuickbooksInvoiceJob and BatchQuickbooksInvoicesJob
ActiveSupport::Notifications.subscribe('qb_invoice_result') do |event|
  NotifyUserOfInvoiceResults.single(**event.payload)
end

ActiveSupport::Notifications.subscribe('qb_invoice_batch_result') do |event|
  NotifyUserOfInvoiceResults.batch(**event.payload)
end
