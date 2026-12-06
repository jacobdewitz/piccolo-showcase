class AddGeneratedColumnToPackDates < ActiveRecord::Migration[7.1]
  def change
    add_column :pack_dates, :net_storage_pails, :virtual,
               type: :float,
               as: "pails_stored - pails_unstored - pails_discarded",
               stored: true
  end
end
