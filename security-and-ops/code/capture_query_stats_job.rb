# Excerpt from app/jobs/capture_query_stats_job.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

# pg_stat_statements only reports totals since the last reset, so it can't show
# how a query's performance changed over time. PgHero solves that by snapshotting
# the view into pghero_query_stats on a schedule (and resetting it), which drives
# the per-query trend charts in the Queries tab.
#
# The snapshots are the only copy of that history, and they grow by one row per
# distinct query every run, so they are pruned after RAW_RETENTION. Before that
# happens each day is rolled up into pghero_query_stats_daily, which is kept
# indefinitely.
class CaptureQueryStatsJob < ApplicationJob
  queue_as :default

  RAW_RETENTION = 90.days

  def perform(*)
    PgHero.capture_query_stats
    roll_up_daily_stats
    PgHero.clean_query_stats(before: RAW_RETENTION.ago)
  end

  private

  # Recomputes yesterday and today on every run, so a day is complete once it
  # has passed and a missed run never leaves a gap.
  def roll_up_daily_stats
    ActiveRecord::Base.connection.execute(<<~SQL.squish)
      INSERT INTO pghero_query_stats_daily (database, "user", query_hash, query, date, total_time, calls)
      SELECT database, COALESCE("user", ''), query_hash, MAX(query), captured_at::date,
             SUM(total_time), SUM(calls)
      FROM pghero_query_stats
      WHERE captured_at >= ((now() AT TIME ZONE 'UTC')::date - 1) AND query_hash IS NOT NULL
      GROUP BY database, COALESCE("user", ''), query_hash, captured_at::date
      ON CONFLICT (database, query_hash, "user", date)
      DO UPDATE SET total_time = EXCLUDED.total_time,
                    calls = EXCLUDED.calls,
                    query = EXCLUDED.query
    SQL
  end
end
