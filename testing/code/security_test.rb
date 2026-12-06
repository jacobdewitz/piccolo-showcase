# Excerpt from test/controllers/security_test.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

require 'test_helper'

# Server-side authorization, CSRF and redirect rules that the UI alone doesn't enforce.
class SecurityTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @other_user = users(:two)
  end

  test 'non-admins cannot make anyone an admin or supervisor' do
    sign_in @user
    patch make_admin_api_user_path(@user), as: :json
    assert_response :forbidden
    assert_not @user.reload.admin?

    patch make_supervisor_api_user_path(@user), as: :json
    assert_response :forbidden
    assert_not @user.reload.supervisor?
  end

  test 'admins can make users admins' do
    @user.update!(admin: true)
    sign_in @user
    patch make_admin_api_user_path(@other_user), as: :json
    assert @other_user.reload.admin?
  end

  test 'the edit page form never changes roles, even for admins' do
    @user.update!(admin: true)
    sign_in @user
    patch user_path(@other_user), params: { user: { sales_team: true, first_name: 'Renamed' } }
    @other_user.reload
    assert_equal 'Renamed', @other_user.first_name
    assert_not @other_user.sales_team?
  end

  test 'supervisors can only change time defaults on other users through the API' do
    @user.update!(supervisor: true)
    sign_in @user
    patch api_user_path(@other_user), params: { user: { default_break_time: 45, first_name: 'Hacked', email: 'hacked@example.com' } }, as: :json
    assert_response :success
    @other_user.reload
    assert_equal 45, @other_user.default_break_time
    assert_not_equal 'Hacked', @other_user.first_name
    assert_not_equal 'hacked@example.com', @other_user.email
  end

  test 'non-admins cannot grant themselves roles through the profile form' do
    sign_in @user
    patch user_path(@user), params: { user: { first_name: 'Renamed', supervisor: true, pcqi: true, sales_team: true } }
    @user.reload
    assert_equal 'Renamed', @user.first_name
    assert_not @user.supervisor?
    assert_not @user.pcqi?
    assert_not @user.sales_team?
  end

  test 'non-admins cannot change roles or other users through the API' do
    sign_in @user
    patch api_user_path(@user), params: { user: { admin: true, supervisor: true, first_name: 'Api' } }, as: :json
    @user.reload
    assert_equal 'Api', @user.first_name
    assert_not @user.admin?
    assert_not @user.supervisor?

    patch api_user_path(@other_user), params: { user: { first_name: 'Hacked' } }, as: :json
    assert_response :forbidden
    assert_not_equal 'Hacked', @other_user.reload.first_name
  end

  test 'the API never grants admin, even to admins' do
    @user.update!(admin: true)
    sign_in @user
    patch api_user_path(@other_user), params: { user: { admin: true, supervisor: true } }, as: :json
    @other_user.reload
    assert_not @other_user.admin?
    assert @other_user.supervisor?
  end

  test 'admin-only pages are blocked for non-admins' do
    sign_in @user
    [admin_path, qb_ids_test_path, remote_backups_path, new_remote_backup_path].each do |path|
      get path
      assert_redirected_to root_path, "expected #{path} to be admin-only"
    end

    assert_no_difference('RemoteBackup.count') do
      post remote_backups_path
    end
    assert_redirected_to root_path

    get api_quickbooks_authenticate_path
    assert_response :forbidden
  end

  test 'attachment downloads and direct uploads require a login' do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('pg_dump output'), filename: 'remote_backup.txt')

    get rails_blob_path(blob)
    assert_redirected_to login_path

    post rails_direct_uploads_path, params: { blob: { filename: 'x.txt', byte_size: 1, checksum: 'x', content_type: 'text/plain' } }
    assert_response :unauthorized

    sign_in @user
    get rails_blob_path(blob)
    assert_response :redirect
    assert_not_equal login_url, response.location
  end

  test 'admin dashboards ignore expired admin sessions' do
    @user.update!(admin: true)
    sign_in @user
    assert Constraints::AdminConstraint.new.matches?(request)

    # Shouldn't this be calling assert ?
    travel SessionAuthentication::SESSION_LIFETIME + 1.minute do
      assert_not Constraints::AdminConstraint.new.matches?(request)
    end
  end

  test 'supervisor hours view is blocked for regular users' do
    sign_in @user
    get supervisor_hours_view_path
    assert_redirected_to root_path
  end

  test 'redirects after create stay on this site' do
    sign_in @user
    post tags_path, params: { tag: { name: 'Offsite' }, next: 'https://evil.example/phish' }
    assert_redirected_to tag_path(Tag.last)

    post tags_path, params: { tag: { name: 'Protocol relative' }, next: '//evil.example/phish' }
    assert_redirected_to tag_path(Tag.last)

    post tags_path, params: { tag: { name: 'Local' }, next: '/production' }
    assert_redirected_to '/production'
  end

  test 'logging in resets the session' do
    get production_path
    session_before_login = session.id
    sign_in @user
    assert_not_equal session_before_login, session.id
    assert_equal @user.id, session[:user_id]
  end

  test 'requests without a CSRF token are rejected' do
    with_forgery_protection do
      sign_in @user
      assert_redirected_to root_path # login itself fails the token check
      assert_nil session[:user_id]

      get login_path
      post login_path, params: { login: { email: @user.email, password: FIXTURE_PASSWORD }, authenticity_token: csrf_token }
      assert_equal @user.id, session[:user_id]

      # Logging in resets the session, which issues a new token
      get users_path
      token = csrf_token

      patch user_path(@user), params: { user: { first_name: 'Forged' } }
      assert_redirected_to root_path
      assert_not_equal 'Forged', @user.reload.first_name

      patch api_user_path(@user), params: { user: { first_name: 'Forged' } }, as: :json
      assert_response :unprocessable_entity
      assert_not_equal 'Forged', @user.reload.first_name

      patch api_user_path(@user), params: { user: { first_name: 'WithToken' } },
            headers: { 'X-CSRF-Token' => token }, as: :json
      assert_response :success
      assert_equal 'WithToken', @user.reload.first_name
    end
  end

  private

  def csrf_token
    css_select('meta[name="csrf-token"]').first['content']
  end

  def with_forgery_protection
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    yield
  ensure
    ActionController::Base.allow_forgery_protection = original
  end
end
