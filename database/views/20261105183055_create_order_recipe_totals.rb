class CreateOrderRecipeTotals < ActiveRecord::Migration[7.1]
  def change
    create_view :order_recipe_totals
  end
end
