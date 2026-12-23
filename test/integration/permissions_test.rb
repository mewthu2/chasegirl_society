require "test_helper"

class PermissionsTest < ActionDispatch::IntegrationTest
  setup do
    @inf = Influencer.create!(name: "Ana", feed_goal: 1, stories_goal: 4, tiktok_goal: 1, cash_value: 1000)
  end

  def login(user)
    post session_path, params: { login: user.email_address, password: "password" }
  end

  test "gerente configura metas e valores" do
    login users(:manager)
    patch influencer_path(@inf), params: { influencer: { stories_goal: 6, cash_value: 1200 } }
    assert_equal [6, 1200.to_d], @inf.reload.then { [_1.stories_goal, _1.cash_value] }
  end

  test "admin também altera metas e valores" do
    login users(:admin)
    patch influencer_path(@inf), params: { influencer: { stories_goal: 6, cash_value: 1200, city: "BH" } }
    @inf.reload
    assert_equal [6, 1200.to_d, "BH"], [@inf.stories_goal, @inf.cash_value, @inf.city]
  end

  test "admin cadastra nova influenciadora com contrato" do
    login users(:admin)
    get influencers_path
    assert_select "a[href=?]", new_influencer_path
    get new_influencer_path
    assert_response :success
    assert_difference "Influencer.count", 1 do
      post influencers_path, params: { influencer: { name: "Bia", instagram: "@bia.chase", city: "SP", cash_value: 5000 } }
    end
    bia = Influencer.order(:id).last
    assert_redirected_to influencer_path(bia)
    assert_equal ["bia.chase", "SP", 5000.to_d], [bia.instagram, bia.city, bia.cash_value]
  end

  test "gerente cadastra nova influenciadora com contrato" do
    login users(:manager)
    assert_difference "Influencer.count", 1 do
      post influencers_path, params: { influencer: { name: "Carol", instagram: "carol", cash_value: 1200 } }
    end
    assert_equal 1200.to_d, Influencer.order(:id).last.cash_value
  end

  test "gerente vê o a pagar mas não os pagos nem registra pagamento" do
    login users(:manager)
    get statements_path
    assert_response :success
    get paid_statements_path
    assert_redirected_to root_path
    st = @inf.statement_for(Date.new(2026, 10, 1))
    st.update!(review_status: "approved", amount_payable: 500)
    post pay_statement_path(st)
    assert_not st.reload.paid?
  end

  test "gerente não gerencia equipe; admin sim" do
    login users(:manager)
    get users_path
    assert_redirected_to root_path
    login users(:admin)
    get users_path
    assert_response :success
  end

  test "influenciadora não acessa telas da equipe" do
    user = @inf.create_user!(email_address: "ana@x.test", password: "password", role: "influencer", activated_at: Time.current)
    login user
    [root_path, ranking_path, reviews_path, statements_path, influencers_path].each do |path|
      get path
      assert_redirected_to portal_path, path
    end
  end

  test "influenciadora vê o status sem comentários internos nem avaliações" do
    prepare_reviews
    login @inf.create_user!(email_address: "ana@x.test", password: "password", role: "influencer", activated_at: Time.current)

    [portal_path, proofs_path, proof_path(@rejected), proof_path(@rated)].each do |path|
      get path
      assert_response :success
      assert_reviews_hidden
      assert_includes response.body, "Recusada" unless path == proof_path(@rated)
      assert_includes response.body, "Aprovada" unless path == proof_path(@rejected)
    end
  end

  test "formulários da influenciadora não mostram estrelas" do
    prepare_reviews
    login @inf.create_user!(email_address: "ana@x.test", password: "password", role: "influencer", activated_at: Time.current)
    [new_proof_path, proof_path(@pending), edit_proof_path(@pending), proofs_path(preview: "0")].each do |path|
      get path
      assert_response :success
      assert_reviews_hidden
    end
  end

  test "influenciadora não pode inserir ou sobrescrever observações internas" do
    prepare_reviews
    login @inf.create_user!(email_address: "ana@x.test", password: "password", role: "influencer", activated_at: Time.current)
    patch proof_path(@pending), params: { proof: { link: "instagram.com/p/editado", description: "alterada" } }
    assert_redirected_to proof_path(@pending)
    assert_equal "Observação privada", @pending.reload.description
    assert_difference "Proof.count", 1 do
      post proofs_path, params: { proof: { kind: "feed", link: "instagram.com/p/novo", description: "inserida" } }
    end
    assert Proof.order(:id).last.description.blank?
  end

  %i[admin manager].each do |role|
    test "#{role} vê comentários internos e avaliações" do
      prepare_reviews
      login users(role)

      preview = { influencer_id: @inf.id, preview: "1" }
      get portal_path(influencer_id: @inf.id)
      assert_response :success
      assert_reviews_hidden
      assert_select "a[href=?]", proof_path(@rated, preview)
      assert_select "a[href=?]", proofs_path(preview)
      assert_select "a[href=?]", new_proof_path(preview)

      [proofs_path(preview), new_proof_path(preview), proof_path(@pending, preview),
       proof_path(@rated, preview), proof_path(@rejected, preview)].each do |path|
        get path
        assert_response :success
        assert_reviews_hidden
      end

      get influencer_path(@inf)
      assert_response :success
      assert_includes response.body, "Nota privada do mês"
      get proofs_path(status: "todas")
      assert_select "input[name=delivery_rating]", 5
      assert_includes response.body, "Motivo privado"
      assert_includes response.body, "Qualidade da entrega: 4 / 5"
      assert_includes response.body, "Observação privada"

      get edit_proof_path(@pending)
      assert_select "textarea[name='proof[description]']", text: /Observação privada/
      patch proof_path(@pending), params: { proof: { description: "Nota revisada" } }
      get proof_path(@pending)
      assert_includes response.body, "Nota revisada"

      get proof_path(@rejected)
      assert_includes response.body, "Motivo privado"
      get proof_path(@rated)
      assert_select "dd", text: /4 \/ 5/
    end
  end

  test "equipe filtra comprovações por influenciadora" do
    bia = Influencer.create!(name: "Bia", feed_goal: 1, cash_value: 500)
    Proof.create!(influencer: @inf, kind: "feed", link: "instagram.com/p/ana", submitted_by: users(:admin))
    Proof.create!(influencer: bia, kind: "feed", link: "instagram.com/p/bia", submitted_by: users(:admin))
    login users(:manager)

    get proofs_path(status: "todas")
    assert_select ".proof-cards > *", 2
    assert_select "select[name=influencer_id] option", text: "Bia"

    get proofs_path(status: "todas", influencer_id: bia.id)
    assert_select ".proof-cards > *", 1
    assert_select "select[name=influencer_id] option[selected]", text: "Bia"
    assert_select "form input[type=hidden][name=status][value=todas]"
    assert_select ".seg a.is-active .count", text: "1"
  end

  private

  def assert_reviews_hidden
    assert_select "input[name=delivery_rating], input[name=approve_now], .delivery-rating, .pc-note", count: 0
    assert_select "textarea[name='proof[description]']", count: 0
    assert_no_match(%r{Observação privada|Nota privada do mês|Motivo privado|Qualidade da entrega|<dt>Análise</dt>|★|&#9733;|4 / 5}, response.body)
  end

  def prepare_reviews
    attrs = { influencer: @inf, kind: "feed", submitted_by: users(:admin), description: "Observação privada" }
    @pending = Proof.create!(**attrs, link: "instagram.com/p/pendente")
    @rejected = Proof.create!(**attrs, link: "instagram.com/p/recusada")
    @rejected.reject!(by: users(:manager), note: "Motivo privado")
    @rated = Proof.create!(**attrs, link: "instagram.com/p/aprovada")
    @rated.approve!(by: users(:manager), delivery_rating: 4)
    @inf.statement_for(Date.current).update!(review_note: "Nota privada do mês")
  end
end
