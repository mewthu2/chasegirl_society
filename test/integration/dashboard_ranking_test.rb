require "test_helper"

class DashboardRankingTest < ActionDispatch::IntegrationTest
  setup do
    @month = Date.current.beginning_of_month
    @ana = Influencer.create!(name: "Ana Ranking", feed_goal: 2, stories_goal: 0, tiktok_goal: 0, cash_value: 1000)
    @bia = Influencer.create!(name: "Bia Ranking", feed_goal: 1, stories_goal: 0, tiktok_goal: 0, cash_value: 1000)
    @sem = Influencer.create!(name: "Sem Nota", feed_goal: 1, stories_goal: 0, tiktok_goal: 0, cash_value: 1000)
    post session_path, params: { login: users(:admin).email_address, password: "password" }
  end

  test "painel mostra médias apenas das avaliações aprovadas da competência" do
    proof_for(@ana, rating: 5)
    proof_for(@ana, rating: 4)
    proof_for(@bia, rating: 3)
    proof_for(@sem, rating: nil)
    proof_for(@ana, rating: 1, status: "pending")
    proof_for(@ana, rating: 1, month: @month.prev_month)
    get root_path, params: { mes: @month.strftime("%Y-%m") }
    assert_response :success
    assert_select '[data-testid="dashboard-rating-overall"] b', text: /4,00 \/ 5/
    assert_select '[data-testid="dashboard-rating-overall"]', text: /3 comprovações avaliadas/
    assert_select "[data-testid='dashboard-rating-#{@ana.id}']", text: /4,50 \/ 5/
    assert_select "[data-testid='dashboard-rating-#{@bia.id}']", text: /3,00 \/ 5/
    assert_select "[data-testid='dashboard-rating-#{@sem.id}']", text: /—/
    assert_select 'a[href*="ranking"]', text: /Ranking/
  end

  test "ranking ordena entregas aprovadas e mostra metas e média" do
    proof_for(@ana, rating: 5)
    proof_for(@ana, rating: 4)
    proof_for(@bia, rating: 3)
    proof_for(@sem, rating: nil)
    proof_for(@bia, rating: 1, status: "pending")
    get ranking_path, params: { mes: @month.strftime("%Y-%m") }
    assert_response :success
    assert_select "[data-testid='ranking-row-#{@ana.id}']" do
      assert_select "td:nth-child(4)", text: "4,50"
      assert_select "td:nth-child(3)", text: "1"
    end
    assert_select "[data-testid='ranking-row-#{@sem.id}']", text: /Sem avaliações/
    assert_operator response.body.index("ranking-row-#{@ana.id}"), :<, response.body.index("ranking-row-#{@bia.id}")
  end

  test "mês sem avaliações não mostra nota zero" do
    get root_path, params: { mes: @month.next_month.strftime("%Y-%m") }
    assert_response :success
    assert_select '[data-testid="dashboard-rating-overall"]', text: /Sem avaliações neste mês/
    get ranking_path, params: { mes: @month.next_month.strftime("%Y-%m") }
    assert_response :success
    assert_select "[data-testid='ranking-row-#{@ana.id}']", text: /Sem avaliações/
  end

  test "ranking conta meses completos nos ultimos 12 meses" do
    @ana.update_columns(created_at: (@month - 13.months).to_time, stories_goal: 1)
    @bia.update_column(:created_at, (@month - 13.months).to_time)
    first = @month - 11.months
    historical_proof(@ana, first, "feed", 2, 5)
    historical_proof(@ana, first, "stories", 1, 3)
    historical_proof(@ana, @month, "feed", 2, 4)
    historical_proof(@ana, @month, "stories", 1, nil)
    historical_proof(@ana, @month - 1.month, "feed", 2, nil)
    historical_proof(@ana, @month - 1.month, "stories", 1, 1, "pending")
    historical_proof(@ana, @month - 12.months, "feed", 2, 1)
    historical_proof(@ana, @month - 12.months, "stories", 1, 1)
    historical_proof(@ana, @month + 1.month, "feed", 2, 1)
    historical_proof(@ana, @month + 1.month, "stories", 1, 1)
    historical_proof(@bia, @month, "feed", 10, 2)
    get ranking_path, params: { mes: first.strftime("%Y-%m") }
    assert_response :success
    assert_select "h1", text: /últimos 12 meses/
    assert_select "p", text: /metas atuais/
    assert_select "th", text: "Metas"
    assert_select "[data-testid='ranking-row-#{@ana.id}']" do
      assert_select "td:nth-child(3)", text: "2"
      assert_select "td:nth-child(4)", text: "4,00"
    end
    assert_select "[data-testid=ranking-row-#{@bia.id}] td:nth-child(3)", text: "1"
    assert_select "[data-testid=ranking-row-#{@sem.id}] td:nth-child(3)", text: "0"
    assert_operator response.body.index("ranking-row-#{@ana.id}"), :<, response.body.index("ranking-row-#{@bia.id}")
  end

  def historical_proof(influencer, month, kind, quantity, rating, status = "approved")
    proof = influencer.proofs.create!(kind: "feed", link: "https://instagram.com/p/#{SecureRandom.hex(4)}", month: @month)
    proof.update_columns(month: month, kind: kind, quantity: quantity, delivery_rating: rating, status: status)
  end

  private

  def proof_for(influencer, rating:, status: "approved", month: @month)
    proof = influencer.proofs.create!(kind: "feed", link: "https://instagram.com/p/#{SecureRandom.hex(4)}", month: @month)
    proof.update_columns(status: status, delivery_rating: rating, month: month)
  end
end
