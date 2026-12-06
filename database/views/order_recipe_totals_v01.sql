-- Size values mirror the OrderItem.size enum: cases 0, bulk_1gal 1, bulk_5gal 3, jars 4.
-- Changing that enum requires a new version of this view.
SELECT
  order_items.order_id,
  order_items.recipe_id,
  COALESCE(SUM(order_items.quantity) FILTER (WHERE order_items.size = 0), 0) AS cases,
  COALESCE(SUM(order_items.quantity) FILTER (WHERE order_items.size = 4), 0) AS jars,
  COALESCE(SUM(order_items.quantity) FILTER (WHERE order_items.size = 1), 0) AS bulk_1gal,
  COALESCE(SUM(order_items.quantity) FILTER (WHERE order_items.size = 3), 0) AS bulk_5gal,
  COALESCE(SUM(
    order_items.quantity * CASE order_items.size
      WHEN 0 THEN 1
      WHEN 4 THEN 1.0 / 12
      WHEN 1 THEN COALESCE(recipes.jars_per_gallon, 8) / 12
      WHEN 3 THEN COALESCE(recipes.jars_per_gallon, 8) * 5 / 12
    END
  ), 0) AS case_equivalents,
  BOOL_OR(order_items.size IN (1, 3)) AS has_bulk_items
FROM order_items
INNER JOIN recipes ON recipes.id = order_items.recipe_id
GROUP BY order_items.order_id, order_items.recipe_id
