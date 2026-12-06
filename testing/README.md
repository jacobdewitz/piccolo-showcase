# Testing

[Back to overview](../README.md)

Piccolo has **125 test files with about 800 tests**, written with Minitest, fixtures, and FactoryBot. Third-party
APIs are stubbed with WebMock, and coverage is measured with SimpleCov.

| Area | Tests |
|---|---|
| Models (including dashboards and concerns) | ~345 |
| Controllers (HTML and API) | ~325 |
| Integrations (QuickBooks, ShipStation) | ~85 |
| Jobs, channels, mailers, subscribers, middleware, helpers | ~50 |

## What I focus on

**Behavior at the boundaries.** The riskiest code talks to systems I don't control, so most integration tests
exercise the failure modes:

- QuickBooks: throttling (429), deleted invoices (error 610), stale sync tokens, expired and rejected tokens, a token
  rotated by another process, duplicate sends, stale claims left by dead workers, and unexpected responses (`418`).
- ShipStation: timeouts, empty `200` responses, malformed JSON, and SSRF-style resource URLs:

  ```ruby
  test 'follows resource urls on the ShipStation API only' do
    evil = stub_request(:any, /evil\.example/)
    # ...
    assert_nil ShipStation::Client.fetch_resource('https://evil.example/orders')
    assert_nil ShipStation::Client.fetch_resource('https://ssapi.shipstation.com@evil.example/orders')
    # ...
    assert_not_requested evil
  end
  ```

**Realistic stubs.** The QuickBooks test helper builds response XML from real `quickbooks-ruby` model objects
(`Quickbooks::Model::Invoice.new(...).to_xml`), so stubs parse exactly like production responses. Error responses use QuickBooks' real fault format and error codes
([helper](../quickbooks-integration/code/test/quickbooks_test_helper.rb)).

**Asserting on the wire, not just the result.** Tests check what was actually sent, for example that the request id
went out as a query param, or that an update was sparse and carried the current `SyncToken`:

```ruby
assert_requested(:post, "#{QB_API}/invoice", query: hash_including({})) do |request|
  request.body.include?('sparse="true"') && request.body.include?('<SyncToken>3</SyncToken>') &&
    request.body.include?('<CustomerRef>77</CustomerRef>')
end
```

**Security as tests.** Authorization rules that the UI hides but the server must enforce have their own tests:
privilege escalation through forms and the API, admin-only pages, expired admin sessions, open redirects, session
reset on login, CSRF rejection, CSP nonce behavior, bot filtering, and the dashboard catalog allowlist (unknown
models, groupings, and filters return 422).

**Dense domain logic gets dense tests.** The time-tracking model alone has 58 tests covering clock events, breaks,
AM/PM correction, and editing totals directly.

## Examples

| File | What it shows |
|---|---|
| [quickbooks create_invoice_test.rb](../quickbooks-integration/code/test/create_invoice_test.rb) | End-to-end sends against stubbed QuickBooks: create, update, recreate, throttle, claim, token refresh |
| [quickbooks_oauth_test.rb](../quickbooks-integration/code/test/quickbooks_oauth_test.rb) | Token rotation, including the "refreshed elsewhere" race |
| [code/batch_invoices_test.rb](code/batch_invoices_test.rb) | Halting a batch on throttling or auth failure |
| [code/client_test.rb](code/client_test.rb) | ShipStation gateway, including SSRF checks |
| [code/security_test.rb](code/security_test.rb) | Authorization, redirects, sessions, CSRF |
| [code/content_security_policy_test.rb](code/content_security_policy_test.rb) | Nonce stability across a session |
| [code/bot_protection_test.rb](code/bot_protection_test.rb) | Middleware filtering |
| [code/graph_data_controller_test.rb](code/graph_data_controller_test.rb) | Allowlist enforcement on the dashboard API |
| [code/widget_builder_test.rb](code/widget_builder_test.rb) | Builder normalization, round trips, and rejection rules |

## What's next

- **CI on every push.** Tests, Brakeman, and bundler-audit run locally today. Moving them into GitHub Actions is next
  on my list.
- **System tests** with Capybara for the pick sheet and inline-editing flows, which today are covered at the
  controller and Turbo Stream level.
