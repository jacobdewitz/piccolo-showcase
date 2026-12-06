# Excerpt from config/initializers/rack_attack.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Rack::Attack configuration for rate limiting.
# Path-based bot blocking is handled by the BotProtection middleware
# (app/middleware/bot_protection.rb) which runs earlier in the stack.

require 'ipaddr'

# -------------------------------------------------------------------
# Cache store – uses Redis in dev/prod, memory store in test
# -------------------------------------------------------------------
Rack::Attack.cache.store = if Rails.env.test?
                             ActiveSupport::Cache::MemoryStore.new
                           else
                             ActiveSupport::Cache::RedisCacheStore.new(
                               url: ENV.fetch('REDIS_URL', 'redis://localhost:6379'),
                               db: 4
                             )
                           end

# -------------------------------------------------------------------
# Safe-lists: never throttle trusted sources
# -------------------------------------------------------------------
Rack::Attack.safelist('allow-localhost') do |req|
  req.ip == '127.0.0.1' || req.ip == '::1'
end

# If employees access from the local network, don't throttle them
PRIVATE_NETWORKS = %w[10.0.0.0/8 172.16.0.0/12 192.168.0.0/16].map { |cidr| IPAddr.new(cidr) }.freeze

Rack::Attack.safelist('allow-private-network') do |req|
  ip = IPAddr.new(req.ip.to_s) rescue nil
  ip && PRIVATE_NETWORKS.any? { |network| network.include?(ip) }
end

# -------------------------------------------------------------------
# Throttles
# -------------------------------------------------------------------

# 1. General page-request rate limit — 1 500 requests per 5 min per IP.
#    Excludes /assets and /api (API has its own throttle below).
#    Generous enough for 20+ users behind a shared corporate IP.
Rack::Attack.throttle('req/ip', limit: 1500, period: 5.minutes) do |req|
  req.ip unless req.path.start_with?('/assets') || req.path.start_with?('/api/')
end

# 2. Login brute-force protection — 5 POST attempts per 5 minutes
Rack::Attack.throttle('logins/ip', limit: 5, period: 5.minutes) do |req|
  req.ip if req.path == '/login' && req.post?
end

# 3. Password reset emails — 2 requests per 20 minutes per IP.
Rack::Attack.throttle('password_resets/ip', limit: 2, period: 20.minutes) do |req|
  req.ip if req.path == '/forgot_password' && req.post?
end

# 4. API rate limit — 2 000 requests per 15 min per IP.
#    Covers the Elm front-ends (picksheet, packing, starting) which
#    make frequent fetch calls to /api/*.
Rack::Attack.throttle('api/ip', limit: 2000, period: 15.minutes) do |req|
  req.ip if req.path.start_with?('/api/')
end

# -------------------------------------------------------------------
# Custom responses
# -------------------------------------------------------------------
Rack::Attack.throttled_responder = lambda do |env|
  retry_after = (env['rack.attack.match_data'] || {})[:period]
  [
    429,
    { 'Content-Type' => 'text/plain', 'Retry-After' => retry_after.to_s },
    ["Rate limit exceeded. Try again later.\n"]
  ]
end
