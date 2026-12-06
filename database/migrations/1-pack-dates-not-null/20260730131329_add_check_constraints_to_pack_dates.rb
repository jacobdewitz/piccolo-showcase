class AddCheckConstraintsToPackDates < ActiveRecord::Migration[7.1]
  COLUMNS = %i[cases_packed bulk_1gal bulk_5gal barrels_emptied barrels_discarded
               pails_stored pails_unstored pails_discarded]

  def up
    COLUMNS.each do |col|
      add_check_constraint :pack_dates, "#{col} IS NOT NULL",
                           name: "pack_dates_#{col}_not_null", validate: false
    end
  end

  def down
    COLUMNS.each do |col|
      remove_check_constraint :pack_dates, name: "pack_dates_#{col}_not_null"
    end
  end
end
