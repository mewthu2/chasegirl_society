require "test_helper"

class MonthlyStatementTest < ActiveSupport::TestCase
  setup do
    @inf = Influencer.create!(name: "Ana", instagram: "ana", feed_goal: 1, stories_goal: 2, tiktok_goal: 0,
                              cash_value: 1000, coupon_code: "CGANA")
    @month = Date.new(2026, 10, 1)
    @admin = users(:admin)
    travel_to Date.new(2026, 10, 15) # comprovações só do mês atual
  end

  def with_fake_coupon(fake)
    ShopifyCoupon.define_singleton_method(:new) { |*| fake }
    yield
  ensure
    ShopifyCoupon.singleton_class.send(:remove_method, :new)
  end

  def fake_coupon(limit: 7, error: nil)
    calls = []
    fake = Object.new
    fake.define_singleton_method(:increment_usage_limit!) { calls << 1; error ? raise(ShopifyCoupon::Error, error) : limit }
    [fake, calls]
  end

  def proof(kind)
    @inf.proofs.create!(kind:, month: @month, link: "https://instagram.com/p/x",
                        images: [fixture_file_upload("story.png", "image/png")])
  end

  def proofs(kind, n) = Array.new(n) { proof(kind) }

  test "calendário: conferência de 1 a 10 do mês seguinte, pagamento dia 10" do
    assert_equal Date.new(2026, 11, 1), MonthlyStatement.review_start(@month)
    assert_equal Date.new(2026, 11, 10), MonthlyStatement.due_date(@month)
    assert_equal :running, MonthlyStatement.phase(@month, Date.new(2026, 10, 31))
    assert_equal :review, MonthlyStatement.phase(@month, Date.new(2026, 11, 10))
    assert_equal :closed, MonthlyStatement.phase(@month, Date.new(2026, 11, 11))
    assert_equal Date.new(2026, 10, 1), MonthlyStatement.review_month(Date.new(2026, 11, 5))
  end

  test "sugestão de valor libera a parte de cada canal cumprido" do
    proof("feed").approve!(by: @admin)
    assert_equal 500.to_d, @inf.statement_for(@month).amount_due
  end

  test "comprovação que fecha as metas aprova o mês sozinha: cupom +1 e a pagar dia 10" do
    fake, calls = fake_coupon(limit: 4)
    with_fake_coupon(fake) do
      assert_not proof("feed").approve!(by: @admin)
      assert_not proofs("stories", 1).first.approve!(by: @admin)
      assert_empty calls
      assert proof("stories").approve!(by: @admin)
      assert_not @inf.statement_for(@month).auto_approve!(by: @admin) # já aprovado: não renova de novo
      assert_raises(ActiveRecord::RecordInvalid) { proof("stories") } # mês fechado para novos envios
    end
    st = @inf.statement_for(@month)
    assert st.approved?
    assert_equal 1000.to_d, st.amount_payable
    assert_equal Date.new(2026, 11, 10), st.due_on
    assert_equal "done", st.coupon_status
    assert_equal 4, st.coupon_usage_limit
    assert_equal 1, calls.size
    assert_includes MonthlyStatement.payable, st
  end

  test "entrega parcial vai para o a pagar proporcional, sem renovar o cupom sozinha" do
    fake, calls = fake_coupon
    with_fake_coupon(fake) { proof("stories").approve!(by: @admin) } # 1 de 2 stories = metade de R$ 500
    st = @inf.statement_for(@month)
    assert st.review_open?
    assert st.partial?
    assert_equal 250.to_d, st.amount_payable
    assert_equal Date.new(2026, 11, 10), st.due_on
    assert_includes MonthlyStatement.payable, st
    assert_empty calls
  end

  test "em análise não conta e voltar a comprovação para análise tira do a pagar" do
    pr = proof("feed")
    assert_equal 0, MonthlyStatement.payable.count
    pr.approve!(by: @admin)
    assert_equal 500.to_d, MonthlyStatement.payable.sum(:amount_payable)
    pr.reopen!(by: @admin)
    assert_equal 0, MonthlyStatement.payable.count
    pr.approve!(by: @admin)
    pr.destroy!
    assert_equal 0, MonthlyStatement.payable.count
  end

  test "entregar além da meta de um canal não paga a mais" do
    3.times { proof("feed").approve!(by: @admin) }
    assert_equal 500.to_d, @inf.statement_for(@month).amount_payable
  end

  test "mudar o combinado recalcula o parcial em aberto, mas não o já pago" do
    proof("feed").approve!(by: @admin)
    @inf.update!(cash_value: 2000)
    st = @inf.statement_for(@month)
    assert_equal 1000.to_d, st.amount_payable
    st.mark_paid!(by: @admin)
    @inf.update!(cash_value: 3000)
    assert_equal 1000.to_d, st.reload.amount_payable
    assert Proof.month_closed?(@inf, @month) # pago: não recebe mais envios
  end

  test "cupom renovado à mão no parcial não renova de novo ao fechar as metas" do
    fake, calls = fake_coupon
    with_fake_coupon(fake) do
      @inf.statement_for(@month).increment_coupon!
      proof("feed").approve!(by: @admin)
      2.times { proof("stories").approve!(by: @admin) }
    end
    assert @inf.statement_for(@month).approved?
    assert_equal 1, calls.size
  end

  test "aprovar com valor ajustado e sem renovar cupom" do
    st = @inf.statement_for(@month)
    fake, calls = fake_coupon
    with_fake_coupon(fake) { st.approve!(by: @admin, amount: "350.5", renew_coupon: false) }
    assert_equal 350.5.to_d, st.amount_payable
    assert_empty calls
  end

  test "reprovar não gera a pagar e reabrir remove o a pagar" do
    st = @inf.statement_for(@month)
    st.reject!(by: @admin, note: "sem marcação")
    assert st.rejected?
    assert_nil st.amount_payable

    with_fake_coupon(fake_coupon.first) { st.approve!(by: @admin, amount: 100) }
    st.reopen!
    assert st.review_open?
    assert_not_includes MonthlyStatement.payable, st
  end

  test "falha na Shopify fica registrada para tentar de novo" do
    st = @inf.statement_for(@month)
    with_fake_coupon(fake_coupon(error: "sem permissão").first) { st.approve!(by: @admin) }
    assert st.approved?
    assert_equal "error", st.coupon_status
    assert_equal "sem permissão", st.coupon_error
  end

  test "pagamento usa o valor aprovado" do
    st = @inf.statement_for(@month)
    with_fake_coupon(fake_coupon.first) { st.approve!(by: @admin, amount: 800) }
    st.mark_paid!(by: @admin)
    assert_equal 800.to_d, st.amount_paid
    assert_not_includes MonthlyStatement.payable, st
  end
end
