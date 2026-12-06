class ValidateRecipeVariantConstraints < ActiveRecord::Migration[7.1]
  def up

    # validate after backfilling in previous migration
    validate_check_constraint :recipe_amounts, name: "recipe_amounts_recipe_variant_not_null"
    validate_check_constraint :batches, name: "batches_recipe_variant_not_null"

    # don't allow null values
    change_column_null :recipe_amounts, :recipe_variant_id, false
    change_column_null :batches, :recipe_variant_id, false

    # remove constraints now that column is not nullable
    remove_check_constraint :recipe_amounts, name: "recipe_amounts_recipe_variant_not_null"
    remove_check_constraint :batches, name: "batches_recipe_variant_not_null"

    validate_foreign_key :recipe_amounts, :recipe_variants
    execute "ALTER TABLE batches VALIDATE CONSTRAINT fk_batches_variant_recipe"

    # Only one ingredient per variant in a recipe amount.
    # We can leave the existing indexes on recipe + ingredient in place
    add_index :recipe_amounts, [:recipe_variant_id, :ingredient_id], unique: true

  end

  def down
    remove_index :recipe_amounts, [:recipe_variant_id, :ingredient_id]
    change_column_null :recipe_amounts, :recipe_variant_id, true
    change_column_null :batches, :recipe_variant_id, true
  end

end
