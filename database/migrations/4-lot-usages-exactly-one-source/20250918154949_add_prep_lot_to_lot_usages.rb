class AddPrepLotToLotUsages < ActiveRecord::Migration[7.0]
  def change
    add_reference :lot_usages, :prep_lot, foreign_key: true, null: true
    
    # Add a check constraint to ensure exactly one of ingredient_lot_id or prep_lot_id is present
    add_check_constraint :lot_usages, 
      "(ingredient_lot_id IS NOT NULL AND prep_lot_id IS NULL) OR (ingredient_lot_id IS NULL AND prep_lot_id IS NOT NULL)",
      name: "lot_usages_exactly_one_lot_type"
  end
end
