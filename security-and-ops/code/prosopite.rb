# Excerpt from config/initializers/prosopite.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# Be sure to restart your server when you modify this file.
#
# Prosopite watches the queries issued during a request and reports groups of
# structurally identical queries fired from the same line of code, which is what
# an N+1 actually looks like. It fingerprints via pg_query (parse tree based),
# so bind values and query log tag comments don't affect grouping.
#
# The gem is in the :development, :test group only.
if defined?(Prosopite) && !Rails.env.production?
  require 'prosopite/middleware/rack'

  # Scans each request and reports on the way out.
  Rails.application.config.middleware.use Prosopite::Middleware::Rack

  Rails.application.config.after_initialize do
    # Report into the normal dev log, where the offending queries already are.
    Prosopite.rails_logger = true

    # Also tee to log/prosopite.log so a whole session's findings can be read
    # without digging through development.log.
    Prosopite.prosopite_logger = true

    # Raising would abort the request mid-render, which is too disruptive for
    # day-to-day dev work. Flip this on temporarily when hunting a specific N+1,
    # or wrap a block in Prosopite.start_raise / Prosopite.stop_raise.
    Prosopite.raise = false

    # Two identical queries from one call site is enough to be worth looking at.
    Prosopite.min_n_queries = 2

    # Call sites that legitimately fire repeated queries. Prosopite already
    # ignores preloading and uniqueness validations via its DEFAULT_ALLOW_LIST.
    Prosopite.allow_stack_paths = [
      # ApplicationController#authorize touches the user on every request.
      'app/controllers/application_controller.rb'
    ]
  end
end
