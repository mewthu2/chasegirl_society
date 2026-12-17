require "test_helper"

class ProofRatingTest < ActionDispatch::IntegrationTest
  setup do
    @inf = Influencer.create!(name: "Ana", feed_goal: 1, stories_goal: 4, tiktok_goal: 0, cash_value: 1000)
    @month = Date.current.beginning_of_month
    @proof = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x", month: @month)
    post session_path, params: { login: users(:admin).email_address, password: "password" }
  end

  test "aprovação exige avaliação válida e a salva" do
    get proof_path(@proof)
    assert_response :success
    assert_select "form[action='#{approve_proof_path(@proof)}'] input[name='delivery_rating']", 5
    [nil, "0", "6", "1.5"].each do |rating|
      post approve_proof_path(@proof), params: { delivery_rating: rating }
      assert_response :redirect
      assert @proof.reload.pending?
      assert_nil @proof.delivery_rating
    end
    post approve_proof_path(@proof), params: { delivery_rating: "4" }
    assert @proof.reload.approved?
    assert_equal 4, @proof.delivery_rating
  end

  test "aprovar ao salvar também exige avaliação" do
    attrs = { influencer_id: @inf.id, kind: "feed", link: "https://instagram.com/p/y", month: @month.to_s }
    assert_no_difference "Proof.count" do
      post proofs_path, params: { proof: attrs, approve_now: "1", delivery_rating: "" }
    end
    assert_response :unprocessable_entity
    assert_difference "Proof.count", 1 do
      post proofs_path, params: { proof: attrs, approve_now: "1", delivery_rating: "5" }
    end
    assert_equal 5, Proof.order(:id).last.delivery_rating
    assert Proof.order(:id).last.approved?
  end
end

