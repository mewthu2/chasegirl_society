require "test_helper"

class InfluencerDeliveryAverageTest < ActionDispatch::IntegrationTest
  setup do
    @influencer = Influencer.create!(name: "Ana", feed_goal: 10, stories_goal: 4, tiktok_goal: 0, cash_value: 1000)
    @month = Date.current.beginning_of_month
    post session_path, params: { login: users(:admin).email_address, password: "password" }
  end

  test "média considera avaliações aprovadas da influenciadora no mês selecionado" do
    proof_for(@influencer, rating: 5)
    proof_for(@influencer, rating: 4)
    proof_for(@influencer, rating: nil)
    proof_for(@influencer, rating: 1, status: "pending")
    proof_for(@influencer, rating: 1, month: @month.prev_month)
    other = Influencer.create!(name: "Outra", feed_goal: 1, stories_goal: 0, tiktok_goal: 0, cash_value: 1000)
    proof_for(other, rating: 1)

    get influencer_path(@influencer), params: { mes: @month.strftime("%Y-%m") }
    assert_response :success
    assert_select '[data-testid="delivery-rating-average"]' do
      assert_select "b", text: /4,50 \/ 5/
      assert_select ".muted", text: /2 comprovações avaliadas/
    end

    get influencer_path(@influencer), params: { mes: @month.prev_month.strftime("%Y-%m") }
    assert_response :success
    assert_select '[data-testid="delivery-rating-average"] b', text: /1,00 \/ 5/
  end

  test "mês sem avaliações não exibe média zero" do
    proof_for(@influencer, rating: nil)
    get influencer_path(@influencer), params: { mes: @month.strftime("%Y-%m") }
    assert_response :success
    assert_select '[data-testid="delivery-rating-average"]' do
      assert_select ".muted", text: /Sem avaliações neste mês/
      assert_select "b", text: /\/ 5/, count: 0
    end
  end


  test "lista exibe média geral por influenciadora em qualquer competência" do
    proof_for(@influencer, rating: 5)
    proof_for(@influencer, rating: 1, month: @month.prev_month)
    proof_for(@influencer, rating: 4, status: "pending")
    proof_for(@influencer, rating: nil)
    other = Influencer.create!(name: "Outra", feed_goal: 1, stories_goal: 0, tiktok_goal: 0, cash_value: 1000)
    sem = Influencer.create!(name: "Sem nota", feed_goal: 1, stories_goal: 0, tiktok_goal: 0, cash_value: 1000)
    proof_for(other, rating: 4)

    [@month, @month.prev_month].each do |month|
      get influencers_path, params: { mes: month.strftime("%Y-%m") }
      assert_response :success
      assert_select "th", text: "Média geral"
      assert_select "[data-testid=influencer-rating-#{@influencer.id}]", text: "3,00"
      assert_select "[data-testid=influencer-rating-#{other.id}]", text: "4,00"
      assert_select "[data-testid=influencer-rating-#{sem.id}]", text: "—"
    end
  end

  private

  def proof_for(influencer, rating:, status: "approved", month: @month)
    proof = influencer.proofs.create!(kind: "feed", link: "https://instagram.com/p/#{SecureRandom.hex(4)}", month: @month)
    proof.update_columns(status: status, delivery_rating: rating, month: month)
    proof
  end
end
