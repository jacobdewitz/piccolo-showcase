# Excerpt from config/initializers/content_security_policy.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy
# For further information see the following documentation
# https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Content-Security-Policy

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    # Inline scripts need a nonce (added automatically below); see request.content_security_policy_nonce
    policy.script_src :self
    policy.style_src :self, :unsafe_inline, 'https://unpkg.com'
    policy.img_src :self, :data, :https
    policy.font_src :self, :data
    policy.connect_src :self, :wss, :ws
    policy.media_src :self
    policy.object_src :none
    policy.child_src :self
    policy.frame_ancestors :none
    policy.form_action :self
    policy.base_uri :self
  end

  # Turbo keeps the CSP of the first page it loads, so the nonce has to stay the same across a session's page
  # visits. Visitors without a session yet (first hit on the login page) get a random one.
  config.content_security_policy_nonce_generator = lambda { |request|
    request.session.id.to_s.presence || SecureRandom.base64(16)
  }
  config.content_security_policy_nonce_directives = %w[script-src]
end
