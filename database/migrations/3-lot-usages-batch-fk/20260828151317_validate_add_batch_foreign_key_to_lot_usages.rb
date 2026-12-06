class ValidateAddBatchForeignKeyToLotUsages < ActiveRecord::Migration[7.1]
  def change
    validate_foreign_key :lot_usages, :batches
  end
end
