# Excerpt from app/controllers/webhooks_controller.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

class WebhooksController < ApplicationController
  skip_before_action :authorize
  skip_forgery_protection
  before_action :verify_shipstation_token!, only: %i[shipstation]

  # This is the webhook endpoint for ShipStation
  def shipstation

    begin
      payload = WebhookPayload.build_from_payload(request.body.read)

      # TODO: queue this for sidekiq to avoid blocking the thread
      ShipStation::Webhooks::Dispatcher.call(payload)

      render json: { status: 200 } # does shipstation do anything with our response?
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.warn { "saving shipstation payload failed: #{e}" }
      render json: { status: 500 }
    end

  end

  private

  # ShipStation can't sign webhooks, so the webhook URL configured in ShipStation carries a shared secret instead:
  # /webhooks/shipstation?token=...
  def verify_shipstation_token!
    expected = ENV['SHIPSTATION_WEBHOOK_TOKEN'].presence ||
               Rails.application.credentials.dig(:shipstation, :webhook_token).presence
    provided = params[:token].to_s
    return if expected && ActiveSupport::SecurityUtils.secure_compare(provided, expected)

    Rails.logger.warn 'Rejected ShipStation webhook with a missing or invalid token'
    head :unauthorized
  end

  # def woocommerce
  #  WebhookPayload.create(
  #    service: "woocommerce",
  #    payload: ActiveSupport::JSON.decode(request.body.read),
  #  )
  #  render json: { status: 200 }
  # end
end
