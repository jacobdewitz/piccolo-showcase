# Excerpt from app/integrations/quickbooks_integration/client/customer.rb (Piccolo). Shared for portfolio review; see NOTICE.md.
# Trimmed for brevity; example names and amounts are generic.

module QuickbooksIntegration
  module Client
    class Customer < Base

      # @param contact [::Contact, nil] nil when the order has no contact yet; the builder reports that before searching
      def initialize(contact, intuit_account: nil)
        super
        @contact = contact
        @quickbooks_id = @contact&.quickbooks_id
      end

      # customer-specific service
      def create_service
        @service = Service.new(:customer, intuit_account: @intuit_account)
      end

      # Looks up the contact's stored QB id first, then falls back to matching by name
      # @return [Quickbooks::Model::Customer]
      # @raise [Errors::UserFixable] if no single QB customer matches
      def find_customer
        if @quickbooks_id
          query_string = make_customer_query_string(@quickbooks_id.to_s, 'Id')
          results = query(query_string)

          # if we don't get a result, meaning we have a bad id, we have to search by name
          results.entries.first || match_qb_customer_by_name
        else
          match_qb_customer_by_name
        end
      end

      #--- BALANCES ----------------------------------------------------------------------------------------------------

      # What one customer owes, summed from their open transactions
      # @!attribute customer_id [String] the QB customer id
      # @!attribute name [String] the QB display name
      # @!attribute total [BigDecimal] can be negative when the customer has unapplied payments or credits
      # @!attribute buckets [Array<Array(String, BigDecimal)>] [label, amount] for every aging bucket, oldest last,
      #   e.g. [['Current', 100.00], ['1 - 30', 0], ...]
      Balance = Data.define(:customer_id, :name, :total, :buckets)

      # The aged receivable detail report's section headers => bucket labels, in display order. The report leaves out
      # sections with no transactions, so this is what gives every customer the same buckets.
      AGING_SECTIONS = {
        'Current' => 'Current',
        '1 - 30 days past due' => '1 - 30',
        '31 - 60 days past due' => '31 - 60',
        '61 - 90 days past due' => '61 - 90',
        '91 or more days past due' => '91 and over'
      }.freeze

      class << self

        # Every customer with open transactions, from one report covering them all. This uses the detail report, since
        # the summary AgedReceivables report has come back empty from QB even when invoices are open.
        # @return [Array<Balance>]
        def fetch_balances
          parse_aged_receivable_detail(fetch_aged_receivable_detail_report)
        end

        # Reads the report's XML directly, since Quickbooks::Model::Report#all_rows drops the customer ids. Each aging
        # section holds a row per open transaction:
        #   <Row type="Section">
        #     <Header><ColData value="1 - 30 days past due"/>...</Header>
        #     <Rows>
        #       <Row type="Data">
        #         <ColData value="2026-11-06"/><ColData value="Invoice" id="101"/><ColData value="1001"/>
        #         <ColData value="Acme Market" id="42"/><ColData value="2026-12-06"/>
        #         <ColData value="100.00"/><ColData value="100.00"/>
        #       </Row>
        #     </Rows>
        #     <Summary>...</Summary>
        #   </Row>
        # @param report [Quickbooks::Model::Report]
        # @return [Array<Balance>]
        def parse_aged_receivable_detail(report)
          customer_column = report.columns.index('Customer')
          balance_column = report.columns.index('Open Balance')
          raise Errors::RequestFailed, 'The aged receivables report is missing columns' unless customer_column && balance_column

          customers = {}
          report.xml.css('Rows > Row[type="Section"]').each do |section|
            label = section_label(section)
            next unless label

            section.css('Row[type="Data"]').each do |row|
              columns = row.elements.select { |element| element.name == 'ColData' }
              customer = columns[customer_column]
              next if customer.nil? || customer['id'].blank?

              amounts = customers[customer['id']] ||= { name: customer['value'].to_s.strip, buckets: Hash.new(0) }
              amounts[:buckets][label] += parse_amount(columns[balance_column]&.[]('value'))
            end
          end

          customers.map do |customer_id, amounts|
            buckets = bucket_labels(amounts[:buckets]).map { |label| [label, BigDecimal(amounts[:buckets][label])] }
            Balance.new(customer_id:, name: amounts[:name], total: buckets.sum { |_label, amount| amount }, buckets:)
          end
        end

        private

        # @return [String, nil] nil for sections that aren't aging buckets
        def section_label(section)
          header = section.at_css('> Header > ColData')&.[]('value').to_s.strip
          return if header.blank?

          AGING_SECTIONS.fetch(header, header)
        end

        # every standard bucket, plus any others QB sent
        def bucket_labels(buckets)
          AGING_SECTIONS.values | buckets.keys
        end

        # blank columns mean nothing is owed
        def parse_amount(value)
          value.blank? ? BigDecimal(0) : BigDecimal(value)
        end

      end

      # @return [Array<Array(String, String, Hash)>] [name, QB field, query options] in the order to try them
      def build_combinations(contact_name)
        combos_to_try = []
        # it should just match the name exactly with no wildcards if the name has been manually added in or selected..
        if contact_name.present?
          combos_to_try += [
            [contact_name, 'DisplayName', { add_wildcards: false }],
            [contact_name, 'FullyQualifiedName', { add_wildcards: false }]
          ]
        end

        if @contact.nickname.present?
          combos_to_try += [
            [@contact.nickname, 'DisplayName', {}],
            [@contact.nickname, 'FullyQualifiedName', {}]
          ]
        end

        if @contact.name.present?
          combos_to_try += [
            [@contact.name, 'DisplayName', {}],
            [@contact.name, 'FullyQualifiedName', {}]
          ]
        end

        combos_to_try
      end

      def match_qb_customer_by_name
        # We use either the manually entered name, the user selected name from a query, or just the contact name itself
        contact_name = @contact.qb_name_manual || @contact.qb_name_auto
        combos_to_try = build_combinations(contact_name)

        combos_to_try.each do |piccolo_name, qb_search_field, options|
          query_string = make_customer_query_string(piccolo_name, qb_search_field, **options)
          customer_collection = query(query_string)
          return customer_collection.entries.first if customer_collection.entries.length == 1

          next unless piccolo_name.include?("'")

          query_string = make_customer_query_string(piccolo_name, qb_search_field, **options, remove_apostrophes: true)
          customer_collection = query(query_string)
          return customer_collection.entries.first if customer_collection.entries.length == 1
        end

        raise Errors::UserFixable,
              "Couldn't find a matching customer name. You can enter the QB name manually in Piccolo on the contact edit page"
      end

      # ... query-string helpers omitted ...

    end
  end
end
