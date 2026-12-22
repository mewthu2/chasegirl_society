require "test_helper"

# Só o Admin lança conteúdo de meses anteriores depois do prazo; mês cumprido ou pago continua fechado.
class AdminPastMonthTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Date.new(2026, 12, 22)
    @sep = Date.new(2026, 9, 1)
    @inf = Influencer.create!(name: "Ana", feed_goal: 1, stories_goal: 4, tiktok_goal: 0, cash_value: 1000)
  end

  def login(role)
    user = User.create!(email_address: "#{role}@x.test", password: "password", role:, activated_at: Time.current,
                        influencer: (@inf if role == "influencer"))
    post session_path, params: { login: user.email_address, password: "password" }
  end

  def submit(month, **extra)
    post proofs_path, params: { proof: { influencer_id: @inf.id, kind: "feed", month: month.to_s, link: "instagram.com/p/abc" }, **extra }
  end

  test "admin escolhe entre o mês atual e os 12 anteriores, com o atual marcado" do
    login "admin"
    get new_proof_path(influencer_id: @inf.id)
    assert_response :success
    assert_select "select[name='proof[month]'] option:not([value=''])", 13
    assert_select "select[name='proof[month]'] option[selected][value='2026-12-01']"
    assert_select "select[name='proof[month]'] option[value='2025-12-01']"
  end

  test "admin lança e aprova conteúdo de mês antigo: entra no a pagar daquele mês" do
    login "admin"
    submit @sep, approve_now: "1", delivery_rating: "5"
    assert_equal @sep, @inf.proofs.last.month
    statement = @inf.statement_for(@sep)
    assert statement.amount_payable.positive?
    assert_equal Date.new(2026, 10, 10), statement.due_on
  end

  test "mês cumprido ou pago não aparece nem aceita envio do admin" do
    login "admin"
    @inf.statement_for(@sep).update_columns(review_status: "approved")
    @inf.statement_for(@sep.next_month).update_columns(payment_status: "paid")
    get new_proof_path(influencer_id: @inf.id)
    assert_select "select[name='proof[month]'] option[value='2026-09-01']", 0
    assert_select "select[name='proof[month]'] option[value='2026-10-01']", 0
    [@sep, @sep.next_month].each do |month|
      submit month
      assert_response :unprocessable_entity
    end
    assert_equal 0, @inf.proofs.count
  end

  test "admin não lança mês futuro" do
    login "admin"
    submit Date.new(2027, 1, 1)
    assert_response :unprocessable_entity
  end

  test "gerente e influenciadora continuam no prazo normal" do
    %w[manager influencer].each do |role|
      login role
      get new_proof_path(influencer_id: @inf.id)
      assert_select "select[name='proof[month]']", 0
      submit @sep
      assert_response :unprocessable_entity
      delete session_path
    end
    assert_equal 0, @inf.proofs.count
  end
end
