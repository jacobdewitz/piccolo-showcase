# Excerpt from app/channels/invoices_channel.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

class InvoicesChannel < ApplicationCable::Channel
  # Each user only hears about the invoices they sent
  def subscribed
    stream_for current_user
  end

  def unsubscribed
    # Any cleanup needed when channel is unsubscribed
  end
end
