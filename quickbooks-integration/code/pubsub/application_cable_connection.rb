# Excerpt from app/channels/application_cable/connection.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = find_verified_user
    end

    private

    def find_verified_user
      session_key = Rails.application.config.session_options[:key]
      SessionAuthentication.user_for(cookies.encrypted[session_key] || {}) || reject_unauthorized_connection
    end
  end
end
