# Excerpt from test/integration/content_security_policy_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

# Inline scripts (importmap, Chartkick, the Elm widgets) are only allowed by nonce, so every one of them has to carry
# the nonce from the header, and the nonce has to stay put across a session for Turbo visits.
class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  test 'scripts are only allowed from this site or by nonce' do
    get login_path
    script_src = csp_directive('script-src')
    assert_match(/'nonce-.+'/, script_src)
    assert_no_match(/unsafe-inline|unsafe-eval/, script_src)
    assert_inline_scripts_carry_nonce
  end

  test 'chart and Elm pages tag their inline scripts with the nonce' do
    sign_in
    order = create(:order)

    [analytics_dashboard_path, edit_order_path(order), picksheet_path].each do |path|
      get path
      assert_response :success, path
      assert_inline_scripts_carry_nonce(path)
    end

    get analytics_dashboard_path
    assert css_select('script:not([src])').any? { |script| script.text.include?('Chartkick') }, 'expected Chartkick charts'
  end

  test 'the nonce stays the same between page visits in a session' do
    sign_in
    get root_path
    first_nonce = nonce
    get orders_path
    assert_equal first_nonce, nonce
  end

  test 'the nonce changes between sessions' do
    sign_in
    get root_path
    first_nonce = nonce
    sign_out
    sign_in
    get root_path
    second_nonce = nonce
    assert_not_equal first_nonce, second_nonce
  end

  private

  def csp_directive(name)
    headers = response.headers['Content-Security-Policy']
    return unless headers

    headers.split(';').map(&:strip).find { |d| d.start_with?(name) }
  end

  def nonce
    csp_directive('script-src')[/'nonce-([^']+)'/, 1]
  end

  def assert_inline_scripts_carry_nonce(path = nil)
    inline_scripts = css_select('script:not([src])')
    assert inline_scripts.any?, "expected inline scripts on #{path}"
    inline_scripts.each do |script|
      assert_equal nonce, script['nonce'], "inline script without the CSP nonce on #{path}: #{script.to_s[0, 120]}"
    end
  end
end
