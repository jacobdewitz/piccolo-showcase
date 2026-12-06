class AddBatchToLotUsages < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  def change
    add_reference :lot_usages, :batch, null: true, index: { algorithm: :concurrently }
  end
end
