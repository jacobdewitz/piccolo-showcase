# Excerpt from app/integrations/quickbooks_integration/client/item.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration
  module Client
    class Item < Base

      def create_service
        @service = Service.new(:item, intuit_account: @intuit_account)
      end

      # Fetch every item an invoice needs in one request, for their current prices and descriptions
      # @param ids [Array<String>]
      # @return [Hash{String => Quickbooks::Model::Item}] keyed by item id
      def find_items(ids)
        ids = ids.compact.uniq
        return {} if ids.empty?

        id_list = ids.map { |id| "'#{escape_string_for_qb(id.to_s)}'" }.join(', ')
        query("SELECT * FROM Item WHERE Id IN (#{id_list})", per_page: ids.size).entries.index_by(&:id)
      end

    end
  end
end
