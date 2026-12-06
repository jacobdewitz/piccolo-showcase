class GenerateDefaultRecipeVariants < ActiveRecord::Migration[7.1]
  def up

    # Create the default recipe variant for each recipe and lock it if batches with that recipe exist
    execute <<~SQL
      INSERT INTO recipe_variants (recipe_id, name, active, locked_at, created_at, updated_at)
      SELECT r.id, 'Main Recipe', TRUE,
             -- only lock the variant if there are batches with the recipe              
             CASE WHEN EXISTS (SELECT 1 FROM batches b WHERE b.recipe_id = r.id)
                  THEN NOW() END,
             -- timestamps
             NOW(), NOW()
      FROM recipes r
    SQL

    # Add nullable columns to become FKs later
    add_column :recipe_amounts, :recipe_variant_id, :bigint
    add_column :batches, :recipe_variant_id, :bigint

    # Backfill the new recipe variant columns with new default variants
    execute <<~SQL
      UPDATE recipe_amounts ra SET recipe_variant_id = v.id
      FROM recipe_variants v WHERE v.recipe_id = ra.recipe_id
    SQL
    execute <<~SQL
      UPDATE batches b SET recipe_variant_id = v.id
      FROM recipe_variants v WHERE v.recipe_id = b.recipe_id
    SQL

    # add the indexes now that they're filled
    add_index :recipe_amounts, :recipe_variant_id
    add_index :batches, :recipe_variant_id

    # Make it a FK, but don't validate yet. don't allow orphaning them with no variant
    add_foreign_key :recipe_amounts, :recipe_variants, on_delete: :restrict, validate: false
    # add the batch index on composite FK to enforce matching variant's recipe with the recipe_id col
    execute <<~SQL
      ALTER TABLE batches
        ADD CONSTRAINT fk_batches_variant_recipe
        FOREIGN KEY (recipe_variant_id, recipe_id)
        REFERENCES recipe_variants (id, recipe_id)
        ON DELETE RESTRICT
        NOT VALID
    SQL

    add_check_constraint :recipe_amounts, "recipe_variant_id IS NOT NULL",
                         name: "recipe_amounts_recipe_variant_not_null", validate: false
    add_check_constraint :batches, "recipe_variant_id IS NOT NULL",
                         name: "batches_recipe_variant_not_null", validate: false

  end

  def down
    remove_check_constraint :recipe_amounts, name: "recipe_amounts_recipe_variant_not_null"
    remove_check_constraint :batches, name: "batches_recipe_variant_not_null"
    execute "ALTER TABLE batches DROP CONSTRAINT fk_batches_variant_recipe"
    remove_foreign_key :recipe_amounts, :recipe_variants
    remove_column :recipe_amounts, :recipe_variant_id
    remove_column :batches, :recipe_variant_id
    execute "DELETE FROM recipe_variants"
  end

end
