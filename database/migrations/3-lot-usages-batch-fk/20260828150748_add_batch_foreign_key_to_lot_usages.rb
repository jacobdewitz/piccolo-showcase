class AddBatchForeignKeyToLotUsages < ActiveRecord::Migration[7.1]
  def change
    add_foreign_key :lot_usages, :batches, on_delete: :restrict, validate: false
  end
end
