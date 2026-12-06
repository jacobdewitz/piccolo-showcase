class CreateRecipeVariants < ActiveRecord::Migration[7.1]
  def change
    create_table :recipe_variants do |t|
      # don't allow variants to be orphaned from deleting recipe
      t.belongs_to :recipe, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :name, null: false
      t.datetime :locked_at, null: true
      t.boolean :active, null: false, default: true
      t.timestamps
    end

    # each variant needs a unique name (case INsensitive), per recipe
    add_index :recipe_variants, "recipe_id, lower(btrim(name))",
              unique: true,
              name: "index_recipe_variants_on_recipe_and_normalized_name"
    # for the multi-col FK constraint to reference later...
    add_index :recipe_variants, [:id, :recipe_id], unique: true,
              name: "index_recipe_variants_on_id_and_recipe_id"

  end
end
