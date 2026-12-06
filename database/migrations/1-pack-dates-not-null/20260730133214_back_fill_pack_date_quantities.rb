class BackFillPackDateQuantities < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  COLUMNS = %i[cases_packed bulk_1gal bulk_5gal barrels_emptied barrels_discarded
               pails_stored pails_unstored pails_discarded]

  def up
    klass = Class.new(ActiveRecord::Base) { self.table_name = "pack_dates" }
    # get rows that have a null value for any of these columns
    null_predicate = COLUMNS.map { |c| "#{c} IS NULL" }.join(" OR ")
    # update any nulls to 0
    set_clause = COLUMNS.map { |c| "#{c} = COALESCE(#{c}, 0)" }.join(", ")

    # few enough rows we don't need to batch it, do it all at once
    klass.unscoped.where(null_predicate).update_all(set_clause)
  end

  def down = raise(ActiveRecord::IrreversibleMigration)
end
