# Excerpt from app/middleware/bot_protection.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Custom middleware to block common bot attack patterns.
# This runs before the Rails router, so blocked requests never generate
# RoutingError noise in the logs and use minimal server resources.
class BotProtection
  # File extensions that this Rails app never serves
  BLOCKED_EXTENSIONS = /\.(php\d?|phtml|asp|aspx|jsp|cgi|env|ini|bak|backup|old|orig|save|swp|sh|py|pl|log|ya?ml|properties|config)$/i

  # Any path segment starting with "." (/.git, /.claude/settings.json, /assets/.env, ...).
  # Checked even under /assets. /.well-known/ is a real standard (security.txt lives there).
  HIDDEN_FILE_PATTERN = %r{/\.(?!well-known/)}

  # Patterns that match known probing/attack paths
  BLOCKED_PATH_PATTERNS = [
    # .env files (the #1 probe in our logs)
    /\.env/,

    # WordPress / CMS probing
    /\/wp-/, /\/wordpress/i, /\/wp\.php/,
    /wlwmanifest\.xml/, /xmlrpc\.php/,

    # PHP info / admin tools
    /phpinfo/i, /phpmyadmin/i, /phpsysinfo/i,

    # Version control / hidden files
    /\/\.git\//, /\/\.svn\//, /\/\.hg\//,
    /\/\.htaccess/, /\/\.htpasswd/,
    /\/\.aws\//, /\/\.sendgrid\//,

    # Common config / secret files at predictable paths
    /\/config\.php/, /\/config\.inc/,
    /\/configuration\.php/,
    /\/settings\.php/, /\/settings\.py/,
    /\/wp-config/, /\/local\.settings\.json/,
    /\/appsettings\.json/, /\/connectionstrings\.json/,
    /\/secrets\.json/, /\/secrets\.yml/, /\/secrets\.js/,
    /\/private\.key/, /\/server\.key/,
    /\/oauth-private\.key/, /\/oauth-public\.key/,
    /\/api_keys\.json/, /\/aws\.json/, /\/gcloud\.json/,
    /\/firebase\.json/, /\/sendgrid\.json/,
    /\/sendgrid_keys/, /\/config\.env/,
    /\/credentials/, # but not /users/123 type paths

    # Package / build files
    /\/package-lock\.json$/, /\/yarn\.lock$/,
    /\/composer\.json$/, /\/package\.json$/,
    /\/webpack-stats\.json/, /\/webpack\.config/,
    /\/vite\.config/, /\/rollup\.config/,
    /\/Makefile$/, /\/Procfile$/,
    /\/now\.json$/, /\/vercel\.json$/, /\/netlify\.toml$/,
    /\/serverless\.yml$/, /\/stack\.json$/,
    /\/docker-compose/, /\/Dockerfile/,

    # Debug / log file access
    /\/debug\.log/, /\/access\.log/, /\/error\.log/,
    /\/development\.log/, /\/laravel\.log/,
    /\/npm-debug\.log/, /\/yarn-debug\.log/,
    /\/server\.log/, /\/app\.log/,
    /\/debug\.txt/, /\/debug\.xml/, /\/debug\.sql/,
    /\/log\.txt$/,

    # SQL dumps
    /\/database\.sql/, /\/backup\.sql/, /\/dump\.sql/,
    /\/mysql\.sql/, /\/site\.sql/, /\/data\.sql/,

    # Server status / info endpoints (Apache, nginx, etc.)
    /\/server-status$/, /\/server-info$/,
    /\/_profiler/, /\/debug\/default/,
    /\/graphql$/, /\/graphiql$/,
    /\/swagger$/, /\/phpMyAdmin/,
    /\/mysql$/, /\/pms$/,
    /\/hc\/restricted/, /\/internal-api$/,
    /\/internal\/config/,

    # Shell scripts
    /\/start\.sh/, /\/run\.sh/, /\/build\.sh/,
    /\/startup\.sh/, /\/docker\.sh/, /\/dump\.sh/,
    /\/cron\.sh/, /\/server\.sh/, /\/configure\.sh/,
    /\/aws-credentials\.sh/,

    # Directory traversal
    /\.\.\//, /\.\.%2f/i, /\.\.%5c/i,

    # Drupal / Joomla / Magento specific
    /\/drupal/i, /\/joomla/i, /\/magento/i,
    /\/opencart/i, /\/prestashop/i,

    # User login probing (for non-Rails CMS systems)
    /\/user\/login$/,

    # Legacy tests / version probing
    /\/legacy\/tests/,

    # Frontend config / secrets bundles at the site root. Root .js and .json can't be
    # blocked wholesale: public/ serves order-items-elm.js and routes respond to .json.
    %r{\A/(app|index|env|env-config|runtime-config|aws-exports|app\.config|config)\.js\z}i,
    %r{\A/(auth|settings|config|key|keyfile|sa|service-account|application_default_credentials)\.json\z}i,
    %r{\A/(gcp|google|firebase)[\w-]*\.json\z}i,
    %r{/appsettings[\w.]*\.json\z}i,
    %r{\A/config[/.]}, %r{\A/env(\.\w+)?\z}, %r{\A/info\z},
    %r{\A/vendor/}, %r{\A/webroot/}, %r{/_environment\z},

    # Spring Boot / Next.js / Laravel Livewire probing
    %r{/actuator(/|\z)}, %r{\A/_next/}, %r{/livewire/},

    # Generic CMS and signup paths this app doesn't have
    %r{\A/(blog|wp|site|news|cms|press|register)/?\z},
    %r{\A/admin/login},
  ].freeze

  # Only block clearly malicious security scanning tools.
  # We intentionally do NOT block curl, python, java, or generic "bot"
  # user agents—those are used by legitimate clients and search engines.
  BLOCKED_USER_AGENTS = [
    /nikto/i, /nmap/i, /sqlmap/i, /w3af/i,
    /masscan/i, /zmap/i, /nuclei/i, /gobuster/i,
    /dirbuster/i, /dirb[^a-z]/i, /wfuzz/i, /ffuf/i,
    /havij/i, /sqlninja/i, /pangolin/i,
    /acunetix/i, /netsparker/i, /appscan/i, /webinspect/i,
    /nessus/i, /openvas/i, /qualys/i,
  ].freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    request = Rack::Request.new(env)
    path = request.path

    if path.match?(HIDDEN_FILE_PATTERN)
      log_blocked(request, "hidden file")
      return forbidden_response
    end

    # The root route is GET-only; POST / is always a scanner.
    if path == '/' && !(request.get? || request.head?)
      log_blocked(request, "non-GET root")
      return forbidden_response
    end

    # Skip checks for assets and ActionCable
    unless path.start_with?('/assets') || path == '/cable'
      if blocked_by_extension?(path)
        log_blocked(request, "blocked extension")
        return forbidden_response
      end

      if blocked_by_path?(path)
        log_blocked(request, "blocked path pattern")
        return forbidden_response
      end

      if blocked_by_user_agent?(request.user_agent)
        log_blocked(request, "blocked user agent: #{request.user_agent}")
        return forbidden_response
      end
    end

    @app.call(env)
  end

  private

  # Would be fun to do this type of stuff if we had more CPU/threads to spare..
  # def tarpit
  #   20.times do
  #     response.stream.write "rails token: 9576.."
  #     sleep rand(2..6)
  #   end
  # end
  #
  # def dummy_response
  #   [200, { 'Content-Type' => 'text/plain' }, ['']]
  # end

  def blocked_by_extension?(path)
    path.match?(BLOCKED_EXTENSIONS)
  end

  def blocked_by_path?(path)
    BLOCKED_PATH_PATTERNS.any? { |pattern| path.match?(pattern) }
  end

  def blocked_by_user_agent?(user_agent)
    return false if user_agent.blank?

    BLOCKED_USER_AGENTS.any? { |pattern| user_agent.match?(pattern) }
  end

  def forbidden_response
    [403, { 'Content-Type' => 'text/plain', 'Connection' => 'close' }, ['Forbidden']]
  end

  def log_blocked(request, reason)
    Rails.logger.info "[BotProtection] #{reason} | IP: #{request.ip} | #{request.request_method} #{request.path}"
  end
end
