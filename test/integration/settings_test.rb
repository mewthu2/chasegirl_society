require "test_helper"

class SettingsTest < ActionDispatch::IntegrationTest
  test "admin configura até que dia do mês seguinte aceita o mês anterior" do
    sign_in_as users(:admin)
    get edit_settings_path
    assert_response :success
    assert_select "select[name=late_submission_day] option[selected][value='10']"

    patch settings_path, params: { late_submission_day: "7" }
    assert_redirected_to edit_settings_path
    assert_equal 7, Setting.late_submission_day

    patch settings_path, params: { late_submission_day: "15" }
    assert_response :unprocessable_entity
    assert_equal 7, Setting.late_submission_day
  end
end
