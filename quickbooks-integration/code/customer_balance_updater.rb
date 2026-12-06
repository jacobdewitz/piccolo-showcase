# Excerpt from app/integrations/quickbooks_integration/customer_balance_updater.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

module QuickbooksIntegration

  # Saves what each customer owes in QB on their contact, so contacts can be shown and sorted by balance without
  # calling QB
  class CustomerBalanceUpdater

    # @!attribute updated [Integer] contacts given a balance from the report
    # @!attribute unmatched [Array<String>] names of QB customers with a balance that no contact matched
    Result = Data.define(:updated, :unmatched)

    def self.call(...) = new.call(...)

    # @return [Result]
    def call(*)
      balances = Client::Customer.fetch_balances
      contact_ids = match_contacts(balances)
      synced_at = Time.current

      Contact.transaction do
        balances.each do |balance|
          contact_id = contact_ids[balance.customer_id]
          next unless contact_id

          Contact.where(id: contact_id).update_all(quickbooks_id: balance.customer_id,
                                                   quickbooks_balance: balance.total,
                                                   quickbooks_balance_buckets: serialize_buckets(balance.buckets),
                                                   quickbooks_balance_synced_at: synced_at)
        end

        # customers who've paid everything off aren't in the report at all
        Contact.in_quickbooks.where.not(id: contact_ids.values)
               .update_all(quickbooks_balance: 0, quickbooks_balance_buckets: [], quickbooks_balance_synced_at: synced_at)
      end

      Result.new(updated: contact_ids.size,
                 unmatched: balances.reject { |balance| contact_ids.key?(balance.customer_id) }.map(&:name))
    end

    private

    # Contacts already linked to a QB customer match by id. The rest match by name, but only when exactly one contact
    # has it, so a balance never lands on the wrong contact.
    # @param balances [Array<Client::Customer::Balance>]
    # @return [Hash{String => Integer}] QB customer id => contact id
    def match_contacts(balances)
      by_id = Contact.where(quickbooks_id: balances.map(&:customer_id)).pluck(:quickbooks_id, :id)
                     .to_h { |quickbooks_id, id| [quickbooks_id.to_s, id] }

      unlinked = balances.reject { |balance| by_id.key?(balance.customer_id) }
      return by_id if unlinked.empty?

      ids_by_name = contact_ids_by_name
      unlinked.each_with_object(by_id) do |balance, matched|
        candidates = ids_by_name.fetch(normalize(balance.name), [])
        next unless candidates.one? && !matched.value?(candidates.first)

        matched[balance.customer_id] = candidates.first
      end
    end

    # @return [Hash{String => Array<Integer>}] each name a contact without a QB id goes by => those contacts' ids
    def contact_ids_by_name
      names = Contact.where(quickbooks_id: nil)
                     .pluck(:id, Arel.sql("metadata->>'quickbooks_name_manual'"),
                            Arel.sql("metadata->>'quickbooks_name_auto'"), :name, :nickname)

      names.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |(id, *contact_names), index|
        contact_names.compact_blank.map { |name| normalize(name) }.uniq.each { |name| index[name] << id }
      end
    end

    def normalize(name)
      name.to_s.squish.downcase
    end

    # Amounts are strings so they keep every cent, since jsonb numbers come back as floats
    def serialize_buckets(buckets)
      buckets.map { |label, amount| { label:, amount: amount.to_s('F') } }
    end

  end
end
