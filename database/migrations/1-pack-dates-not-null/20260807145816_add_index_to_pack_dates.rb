class AddIndexToPackDates < ActiveRecord::Migration[7.1]
  def change
    add_index :pack_dates, [:batch_id, :recipe_id]
    remove_index :pack_dates, :batch_id
  end
end
