# Excerpt from test/middleware/bot_protection_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

class BotProtectionTest < ActiveSupport::TestCase
  # Paths taken from production RoutingError logs.
  PROBE_PATHS = %w[
    /.env /assets/.env /.git/config /.cursor/mcp.json /.claude/settings.json /.claude/settings.local.json
    /.amplifyrc /.docker/config.json /.boto /.git-credentials /.github/workflows/deploy.yml /.gitlab-ci.yml
    /.netrc /.gitmodules /.npmrc /.s3cfg /.config/gcloud/application_default_credentials.json
    /actuator/env /api/actuator/env /_next/static /livewire/update /login/livewire/update
    /admin/login /admin/login/livewire/update /register /register/livewire/update
    /blog /wp /site /news /cms /press /wp-login.php /phpinfo.php
    /app.config.js /app.js /aws-exports.js /config.js /env-config.js /env.js /index.js /runtime-config.js
    /auth.json /config.json /settings.json /appsettings.Development.json /appsettings.Production.json
    /service-account.json /sa.json /key.json /keyfile.json /application_default_credentials.json
    /gcp-key.json /gcp-credentials.json /gcp-sa.json /google-credentials.json /google-key.json
    /firebase-adminsdk.json /firebase-key.json
    /config.yaml /config/config.js /config/aws.yml /config/database.yml /sentry.properties /web.config
    /env /env.txt /info /_environment /webroot/index.php/_environment /vendor/composer/installed.json
  ].freeze

  # Real routes and public/ files that must keep working.
  ALLOWED_PATHS = %w[
    / /admin /login /logout /production /analytics_dashboard /central_time_clock /starting_sheet
    /orders /orders.json /orders/12 /orders/12/edit /api/orders /api/users/3.json
    /user_settings /dashboard_widgets /filter_presets/5 /product_counts /remote_backups/1 /webhooks
    /sidekiq /pghero /cable
    /assets/application-abc123.js /order-items-elm.js /elm/order_items_field.js
    /robots.txt /security.txt /.well-known/security.txt /favicon.ico
    /rails/active_storage/blobs/redirect/abc/piccolo_production_db_backup_2026-11-01.sql
  ].freeze

  setup do
    app = BotProtection.new(->(_env) { [200, { 'Content-Type' => 'text/plain' }, ['ok']] })
    @request = Rack::MockRequest.new(app)
  end

  test 'blocks probe paths' do
    allowed = PROBE_PATHS.reject { |path| @request.get(path).status == 403 }
    assert_empty allowed, 'expected these probe paths to be blocked'
  end

  test 'allows real routes and public files' do
    blocked = ALLOWED_PATHS.reject { |path| @request.get(path).status == 200 }
    assert_empty blocked, 'expected these paths to reach the app'
  end

  test 'blocks non-GET requests to the root path' do
    assert_equal 403, @request.post('/').status
    assert_equal 403, @request.put('/').status
  end

  test 'allows GET and HEAD to the root path' do
    assert_equal 200, @request.get('/').status
    assert_equal 200, @request.head('/').status
  end

  test 'allows POST to other paths' do
    assert_equal 200, @request.post('/webhooks').status
    assert_equal 200, @request.post('/login').status
  end

  test 'blocks scanner user agents but not generic clients' do
    assert_equal 403, @request.get('/orders', 'HTTP_USER_AGENT' => 'sqlmap/1.7').status
    assert_equal 403, @request.get('/orders', 'HTTP_USER_AGENT' => 'Mozilla/5.0 (Nikto/2.5.0)').status
    assert_equal 200, @request.get('/orders', 'HTTP_USER_AGENT' => 'curl/8.4.0').status
    assert_equal 200, @request.get('/orders', 'HTTP_USER_AGENT' => 'python-requests/2.31').status
  end

  test 'does not check user agent on asset requests' do
    assert_equal 200, @request.get('/assets/application-abc123.js', 'HTTP_USER_AGENT' => 'sqlmap/1.7').status
  end
end
