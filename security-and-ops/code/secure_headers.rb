# Excerpt from config/initializers/secure_headers.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Secure Headers – adds security-related HTTP headers to every response.
# See https://github.com/github/secure_headers for full documentation.

SecureHeaders::Configuration.default do |config|
  # Prevent clickjacking — DENY means no one can iframe this site
  config.x_frame_options = "DENY"

  # Prevent MIME type sniffing
  config.x_content_type_options = "nosniff"

  # Enable browser XSS filter (legacy, but harmless)
  config.x_xss_protection = "1; mode=block"

  # Strict Transport Security – force HTTPS for 1 year + subdomains
  config.hsts = "max-age=31536000; includeSubDomains"

  # The Content Security Policy is set in config/initializers/content_security_policy.rb instead, because Rails'
  # nonces are what importmap, Chartkick and Turbo add to their script tags.
  config.csp = SecureHeaders::OPT_OUT

  # Referrer Policy
  config.referrer_policy = %w(strict-origin-when-cross-origin)

  # Note: Permissions-Policy header is not supported by secure_headers 7.x.
  # If needed, add it manually via a before_action in ApplicationController.
end
