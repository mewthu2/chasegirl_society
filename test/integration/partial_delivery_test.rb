require "test_helper"

# Entrega parcial: aparece no A pagar do mês certo e a equipe pode renovar o cupom manualmente.
class PartialDeliveryTest < ActionDispatch::IntegrationTest
  setup do
    @inf = Influencer.create!(name: "Ana", instagram: "ana", feed_goal: 1, stories_goal: 4, tiktok_goal: 0,
                              cash_value: 1000, coupon_code: "CGANA")
    @month = Date.current.beginning_of_month
    post session_path, params: { login: users(:admin).email_address, password: "password" }
  end

  def deliver_feed
    @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x", month: @month).approve!(by: users(:admin))
  end

  def mes(month) = month.strftime("%Y-%m")

  test "card A pagar do painel é do mês escolhido" do
    deliver_feed
    get root_path(mes: mes(@month))
    assert_select "a.kpi[href='#{statements_path(mes: mes(@month))}'] .kpi-value", text: /500,00/
    get root_path(mes: mes(@month.prev_month))
    assert_select "a.kpi[href='#{statements_path(mes: mes(@month.prev_month))}'] .kpi-value", text: /\s0,00/
  end

  test "parcial aparece no a pagar do mês" do
    deliver_feed
    get statements_path(mes: mes(@month))
    assert_select "tbody tr", count: 1, text: /Ana.*Parcial.*500,00/m
  end

  test "com alguma entrega dá para renovar o cupom manualmente" do
    deliver_feed
    st = @inf.statement_for(@month)
    get reviews_path(mes: mes(@month))
    assert_select "form[action='#{coupon_review_path(st)}']"

    fake = Object.new
    fake.define_singleton_method(:increment_usage_limit!) { 3 }
    ShopifyCoupon.define_singleton_method(:new) { |*| fake }
    begin
      post coupon_review_path(st)
    ensure
      ShopifyCoupon.singleton_class.send(:remove_method, :new)
    end
    assert st.reload.coupon_done?
    assert st.review_open?
  end

  test "sem nenhuma entrega não renova" do
    st = @inf.statement_for(@month)
    get reviews_path(mes: mes(@month))
    assert_select "form[action='#{coupon_review_path(st)}']", count: 0
    post coupon_review_path(st)
    assert_equal "none", st.reload.coupon_status
  end
end
