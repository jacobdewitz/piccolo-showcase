# Excerpt from app/integrations/quickbooks_integration/adapter/base.rb (Piccolo). Shared for portfolio review; see NOTICE.md.
# The real mapping tables are replaced with a few generic entries.

module QuickbooksIntegration
  module Adapter
    class Base

      # name of the discount item in QuickbooksReferenceData
      DISCOUNT_ITEM_KEY = 'discount'

      # Piccolo pricing schemes => the prefix QB item names use for that price list,
      # e.g. an item for wholesale cases of 15oz jars is named "<code>w-whol15"
      PRICING_SCHEMES_TO_QB_VARIANTS = {
        'distributor' => 'dist',
        'wholesale' => 'whol',
        'local_delivery' => 'whol',
        'ups' => 'ups'
        # ... more pricing schemes ...
      }.freeze

      PICCOLO_TO_QB_SIZES = {
        'bulk_1gal' => '1gal',
        'bulk_5gal' => '5gal'
      }.freeze

      # map out the general shape/interface for QB data
      # most things will be specific to the type of object, so just anything that is a constant we put here,
      # or any methods we want to enforce for the interface
      def initialize
        populate_fields
      end

      # enforce subclasses defining their own
      def populate_fields
        raise NotImplementedError
      end

    end
  end
end
