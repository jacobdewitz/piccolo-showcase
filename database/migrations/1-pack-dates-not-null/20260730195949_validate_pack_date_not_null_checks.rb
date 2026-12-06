class ValidatePackDateNotNullChecks < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  COLUMNS = %i[cases_packed bulk_1gal bulk_5gal barrels_emptied barrels_discarded
               pails_stored pails_unstored pails_discarded]

  def up
    COLUMNS.each do |col|
      validate_check_constraint :pack_dates, name: "pack_dates_#{col}_not_null"
      change_column_null :pack_dates, col, false
    end
  end

  def down
    COLUMNS.each { |col| change_column_null :pack_dates, col, true }
  end

end
